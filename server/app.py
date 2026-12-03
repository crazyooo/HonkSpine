#!/usr/bin/env python3
"""HonkSpine lightweight online leaderboard, friend rooms, poke service & public web board.

Zero third-party dependencies: runs on Python 3.10+ stdlib + SQLite.
"""
from __future__ import annotations

import datetime as dt
import hashlib
import hmac
import json
import os
import random
import re
import secrets
import sqlite3
import threading
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

TZ_OFFSET_HOURS = int(os.environ.get("HONK_TZ_OFFSET_HOURS", "8"))
APP_TZ = dt.timezone(dt.timedelta(hours=TZ_OFFSET_HOURS))
DOWNLOAD_URL = os.environ.get("HONK_DOWNLOAD_URL", "https://github.com/crazyooo/HonkSpine/releases/latest")
SITE_TITLE = os.environ.get("HONK_SITE_TITLE", "HonkSpine · 大鹅督察实时脊柱天梯")

ROOM_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
UUID_RE = re.compile(r"^[0-9a-fA-F-]{8,64}$")
ROOM_RE = re.compile(r"^[A-Z0-9-]{4,20}$")
ALLOWED_STATES = {"good", "warning", "critical", "truce", "sleeping", "offline"}


def now_utc() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


def current_day_key(ts: dt.datetime | None = None) -> str:
    local = (ts or now_utc()).astimezone(APP_TZ)
    return local.strftime("%Y-%m-%d")


def current_week_key(ts: dt.datetime | None = None) -> str:
    local = (ts or now_utc()).astimezone(APP_TZ)
    iso = local.isocalendar()
    return f"{iso.year}-W{iso.week:02d}"


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def clean_nickname(raw: str) -> str:
    name = re.sub(r"[\r\n\t]+", " ", (raw or "").strip())
    return (name[:20] if name else "匿名大鹅宿主")


def rank_title(level: int) -> str:
    if level <= 1:
        return "碳基大虾"
    if level <= 3:
        return "直板萌新"
    if level <= 6:
        return "护颈学徒"
    if level <= 9:
        return "天鹅颈卫士"
    if level <= 14:
        return "脊柱战神"
    return "赛博金刚脊"


class HonkDB:
    def __init__(self, db_path: str | Path):
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self.conn = sqlite3.connect(str(self.db_path), check_same_thread=False)
        self.conn.row_factory = sqlite3.Row
        self.conn.execute("PRAGMA journal_mode=WAL;")
        self.conn.execute("PRAGMA foreign_keys=ON;")
        self._init_schema()

    def close(self) -> None:
        with self._lock:
            self.conn.close()

    def _init_schema(self) -> None:
        with self._lock:
            self.conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS players (
                    user_uuid TEXT PRIMARY KEY,
                    token_hash TEXT NOT NULL,
                    nickname TEXT NOT NULL,
                    level INTEGER NOT NULL DEFAULT 1,
                    total_xp INTEGER NOT NULL DEFAULT 0,
                    streak_seconds INTEGER NOT NULL DEFAULT 0,
                    status TEXT NOT NULL DEFAULT 'good',
                    room_code TEXT,
                    share_global INTEGER NOT NULL DEFAULT 1,
                    last_seen_ts REAL NOT NULL DEFAULT 0,
                    last_day_key TEXT,
                    last_reported_today_xp INTEGER NOT NULL DEFAULT 0
                );

                CREATE TABLE IF NOT EXISTS daily_scores (
                    day_key TEXT NOT NULL,
                    week_key TEXT NOT NULL,
                    user_uuid TEXT NOT NULL,
                    xp INTEGER NOT NULL DEFAULT 0,
                    longest_streak INTEGER NOT NULL DEFAULT 0,
                    critiques INTEGER NOT NULL DEFAULT 0,
                    perfect_parries INTEGER NOT NULL DEFAULT 0,
                    updated_ts REAL NOT NULL,
                    PRIMARY KEY (day_key, user_uuid),
                    FOREIGN KEY (user_uuid) REFERENCES players(user_uuid) ON DELETE CASCADE
                );
                CREATE INDEX IF NOT EXISTS idx_daily_week ON daily_scores(week_key, user_uuid);

                CREATE TABLE IF NOT EXISTS rooms (
                    room_code TEXT PRIMARY KEY,
                    room_name TEXT NOT NULL,
                    creator_uuid TEXT NOT NULL,
                    created_ts REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS pokes (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    from_uuid TEXT NOT NULL,
                    from_name TEXT NOT NULL,
                    to_uuid TEXT NOT NULL,
                    message TEXT NOT NULL,
                    created_ts REAL NOT NULL,
                    delivered INTEGER NOT NULL DEFAULT 0
                );
                CREATE INDEX IF NOT EXISTS idx_pokes_target ON pokes(to_uuid, delivered, created_ts);
                """
            )
            self.conn.commit()

    def _verify_or_register(self, user_uuid: str, token: str, nickname: str, now_ts: float) -> tuple[bool, sqlite3.Row | None]:
        row = self.conn.execute("SELECT * FROM players WHERE user_uuid = ?", (user_uuid,)).fetchone()
        th = hash_token(token)
        if row is None:
            self.conn.execute(
                """
                INSERT INTO players (user_uuid, token_hash, nickname, last_seen_ts)
                VALUES (?, ?, ?, ?)
                """,
                (user_uuid, th, nickname, now_ts),
            )
            row = self.conn.execute("SELECT * FROM players WHERE user_uuid = ?", (user_uuid,)).fetchone()
            return True, row
        if not hmac.compare_digest(row["token_hash"], th):
            return False, None
        return True, row

    def heartbeat(self, payload: dict[str, Any], now: dt.datetime | None = None) -> tuple[int, dict[str, Any]]:
        ts_dt = now or now_utc()
        now_ts = ts_dt.timestamp()
        user_uuid = str(payload.get("user_uuid", "")).strip()
        token = str(payload.get("auth_token", "")).strip()
        if not UUID_RE.match(user_uuid) or len(token) < 16:
            return HTTPStatus.BAD_REQUEST, {"error": "invalid user_uuid or auth_token"}

        nickname = clean_nickname(str(payload.get("nickname", "")))
        level = max(1, min(999, int(payload.get("level", 1))))
        total_xp = max(0, min(10_000_000, int(payload.get("total_xp", 0))))
        today_xp = max(0, min(50_000, int(payload.get("today_xp", 0))))
        streak = max(0, min(86_400, int(payload.get("streak_seconds", 0))))
        longest_streak = max(0, min(86_400, int(payload.get("longest_streak", 0))))
        critiques = max(0, min(10_000, int(payload.get("critiques", 0))))
        perfect_parries = max(0, min(10_000, int(payload.get("perfect_parries", 0))))
        status = str(payload.get("status", "good"))
        if status not in ALLOWED_STATES:
            status = "good"
        share_global = 1 if bool(payload.get("share_global", True)) else 0
        raw_room = payload.get("room_code")
        room_code: str | None = None
        if isinstance(raw_room, str) and raw_room.strip():
            rc = raw_room.strip().upper()
            if ROOM_RE.match(rc):
                room_code = rc

        day_key = current_day_key(ts_dt)
        week_key = current_week_key(ts_dt)

        with self._lock:
            ok, existing = self._verify_or_register(user_uuid, token, nickname, now_ts)
            if not ok or existing is None:
                return HTTPStatus.UNAUTHORIZED, {"error": "auth_token mismatch"}

            # Light anti-cheat rate clamp on same-day XP spikes:
            # max normal earning is 10 XP/min + 100 XP stretch bonus per 30 min.
            clamped_today_xp = today_xp
            if existing["last_day_key"] == day_key and existing["last_seen_ts"] > 0:
                elapsed_min = max(1.0, (now_ts - float(existing["last_seen_ts"])) / 60.0)
                prev_xp = int(existing["last_reported_today_xp"])
                max_delta = int(elapsed_min * 12) + 120
                if today_xp > prev_xp + max_delta:
                    clamped_today_xp = prev_xp + max_delta
            elif existing["last_day_key"] != day_key:
                # Cap brand-new day first report reasonably by minutes elapsed since local midnight.
                local = ts_dt.astimezone(APP_TZ)
                mins_since_midnight = local.hour * 60 + local.minute + 1
                max_possible = mins_since_midnight * 11 + 250
                clamped_today_xp = min(today_xp, max_possible)

            # Verify room exists if specified; otherwise keep None.
            if room_code is not None:
                found_room = self.conn.execute("SELECT 1 FROM rooms WHERE room_code = ?", (room_code,)).fetchone()
                if found_room is None:
                    room_code = existing["room_code"]

            self.conn.execute(
                """
                UPDATE players
                SET nickname = ?, level = ?, total_xp = ?, streak_seconds = ?, status = ?,
                    room_code = ?, share_global = ?, last_seen_ts = ?, last_day_key = ?, last_reported_today_xp = ?
                WHERE user_uuid = ?
                """,
                (
                    nickname, level, total_xp, streak, status,
                    room_code, share_global, now_ts, day_key, clamped_today_xp, user_uuid,
                ),
            )
            self.conn.execute(
                """
                INSERT INTO daily_scores (day_key, week_key, user_uuid, xp, longest_streak, critiques, perfect_parries, updated_ts)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(day_key, user_uuid) DO UPDATE SET
                    week_key = excluded.week_key,
                    xp = excluded.xp,
                    longest_streak = MAX(daily_scores.longest_streak, excluded.longest_streak),
                    critiques = MAX(daily_scores.critiques, excluded.critiques),
                    perfect_parries = MAX(daily_scores.perfect_parries, excluded.perfect_parries),
                    updated_ts = excluded.updated_ts
                """,
                (day_key, week_key, user_uuid, clamped_today_xp, longest_streak, critiques, perfect_parries, now_ts),
            )

            # Fetch undelivered pokes for this user right inside heartbeat response!
            poke_rows = self.conn.execute(
                """
                SELECT id, from_name, message, created_ts
                FROM pokes
                WHERE to_uuid = ? AND delivered = 0 AND created_ts >= ?
                ORDER BY created_ts ASC
                LIMIT 5
                """,
                (user_uuid, now_ts - 3600),
            ).fetchall()
            if poke_rows:
                ids = [r["id"] for r in poke_rows]
                placeholders = ",".join("?" for _ in ids)
                self.conn.execute(f"UPDATE pokes SET delivered = 1 WHERE id IN ({placeholders})", ids)
            self.conn.commit()

        return HTTPStatus.OK, {
            "ok": True,
            "day_key": day_key,
            "week_key": week_key,
            "accepted_today_xp": clamped_today_xp,
            "room_code": room_code,
            "pokes": [
                {"id": r["id"], "from_name": r["from_name"], "message": r["message"], "created_ts": r["created_ts"]}
                for r in poke_rows
            ],
        }

    def create_room(self, payload: dict[str, Any], now: dt.datetime | None = None) -> tuple[int, dict[str, Any]]:
        now_ts = (now or now_utc()).timestamp()
        user_uuid = str(payload.get("user_uuid", "")).strip()
        token = str(payload.get("auth_token", "")).strip()
        nickname = clean_nickname(str(payload.get("nickname", "")))
        room_name = clean_nickname(str(payload.get("room_name", "") or "大鹅护颈小分队"))
        if not UUID_RE.match(user_uuid) or len(token) < 16:
            return HTTPStatus.BAD_REQUEST, {"error": "invalid user_uuid or auth_token"}

        with self._lock:
            ok, _ = self._verify_or_register(user_uuid, token, nickname, now_ts)
            if not ok:
                return HTTPStatus.UNAUTHORIZED, {"error": "auth_token mismatch"}
            code = ""
            for _ in range(16):
                suffix = "".join(random.SystemRandom().choice(ROOM_ALPHABET) for _ in range(4))
                candidate = f"GOOSE-{suffix}"
                if self.conn.execute("SELECT 1 FROM rooms WHERE room_code = ?", (candidate,)).fetchone() is None:
                    code = candidate
                    break
            if not code:
                code = f"GOOSE-{secrets.token_hex(2).upper()}"
            self.conn.execute(
                "INSERT INTO rooms (room_code, room_name, creator_uuid, created_ts) VALUES (?, ?, ?, ?)",
                (code, room_name, user_uuid, now_ts),
            )
            self.conn.execute("UPDATE players SET room_code = ?, nickname = ? WHERE user_uuid = ?", (code, nickname, user_uuid))
            self.conn.commit()
        return HTTPStatus.OK, {"ok": True, "room_code": code, "room_name": room_name}

    def join_room(self, payload: dict[str, Any], now: dt.datetime | None = None) -> tuple[int, dict[str, Any]]:
        now_ts = (now or now_utc()).timestamp()
        user_uuid = str(payload.get("user_uuid", "")).strip()
        token = str(payload.get("auth_token", "")).strip()
        nickname = clean_nickname(str(payload.get("nickname", "")))
        room_code = str(payload.get("room_code", "")).strip().upper()
        if not UUID_RE.match(user_uuid) or len(token) < 16:
            return HTTPStatus.BAD_REQUEST, {"error": "invalid user_uuid or auth_token"}
        if not ROOM_RE.match(room_code):
            return HTTPStatus.BAD_REQUEST, {"error": "invalid room_code"}

        with self._lock:
            ok, _ = self._verify_or_register(user_uuid, token, nickname, now_ts)
            if not ok:
                return HTTPStatus.UNAUTHORIZED, {"error": "auth_token mismatch"}
            room = self.conn.execute("SELECT room_code, room_name FROM rooms WHERE room_code = ?", (room_code,)).fetchone()
            if room is None:
                return HTTPStatus.NOT_FOUND, {"error": "房间码不存在，请核对后重试"}
            self.conn.execute("UPDATE players SET room_code = ?, nickname = ? WHERE user_uuid = ?", (room_code, nickname, user_uuid))
            self.conn.commit()
        return HTTPStatus.OK, {"ok": True, "room_code": room["room_code"], "room_name": room["room_name"]}

    def leave_room(self, payload: dict[str, Any], now: dt.datetime | None = None) -> tuple[int, dict[str, Any]]:
        now_ts = (now or now_utc()).timestamp()
        user_uuid = str(payload.get("user_uuid", "")).strip()
        token = str(payload.get("auth_token", "")).strip()
        if not UUID_RE.match(user_uuid) or len(token) < 16:
            return HTTPStatus.BAD_REQUEST, {"error": "invalid user_uuid or auth_token"}
        with self._lock:
            ok, _ = self._verify_or_register(user_uuid, token, "大鹅宿主", now_ts)
            if not ok:
                return HTTPStatus.UNAUTHORIZED, {"error": "auth_token mismatch"}
            self.conn.execute("UPDATE players SET room_code = NULL WHERE user_uuid = ?", (user_uuid,))
            self.conn.commit()
        return HTTPStatus.OK, {"ok": True}

    def poke(self, payload: dict[str, Any], now: dt.datetime | None = None) -> tuple[int, dict[str, Any]]:
        now_ts = (now or now_utc()).timestamp()
        from_uuid = str(payload.get("user_uuid", "")).strip()
        token = str(payload.get("auth_token", "")).strip()
        to_uuid = str(payload.get("target_uuid", "")).strip()
        if not UUID_RE.match(from_uuid) or not UUID_RE.match(to_uuid) or len(token) < 16:
            return HTTPStatus.BAD_REQUEST, {"error": "invalid parameters"}
        if from_uuid == to_uuid:
            return HTTPStatus.BAD_REQUEST, {"error": "不能隔空嘎自己"}

        with self._lock:
            ok, sender = self._verify_or_register(from_uuid, token, "好友", now_ts)
            if not ok or sender is None:
                return HTTPStatus.UNAUTHORIZED, {"error": "auth_token mismatch"}
            target = self.conn.execute("SELECT user_uuid, nickname, room_code, share_global FROM players WHERE user_uuid = ?", (to_uuid,)).fetchone()
            if target is None:
                return HTTPStatus.NOT_FOUND, {"error": "目标玩家不存在"}
            # Allow poking room teammates or global public players.
            same_room = sender["room_code"] is not None and sender["room_code"] == target["room_code"]
            if not same_room and not target["share_global"]:
                return HTTPStatus.FORBIDDEN, {"error": "对方未开启公开互动"}

            recent = self.conn.execute(
                "SELECT created_ts FROM pokes WHERE from_uuid = ? AND to_uuid = ? ORDER BY created_ts DESC LIMIT 1",
                (from_uuid, to_uuid),
            ).fetchone()
            if recent is not None and now_ts - float(recent["created_ts"]) < 600:
                wait_sec = int(600 - (now_ts - float(recent["created_ts"])))
                return HTTPStatus.TOO_MANY_REQUESTS, {"error": f"刚嘎过 TA，{max(1, wait_sec // 60)} 分钟后再提醒吧"}

            from_name = sender["nickname"]
            message = f"好友「{from_name}」隔空嘎了你一下：快挺直腰板！"
            self.conn.execute(
                "INSERT INTO pokes (from_uuid, from_name, to_uuid, message, created_ts, delivered) VALUES (?, ?, ?, ?, ?, 0)",
                (from_uuid, from_name, to_uuid, message, now_ts),
            )
            self.conn.commit()
        return HTTPStatus.OK, {"ok": True, "message": f"已向「{target['nickname']}」发射隔空大鹅提醒！"}

    def leaderboard(self, scope: str = "global", period: str = "today", room_code: str | None = None,
                    limit: int = 50, now: dt.datetime | None = None) -> tuple[int, dict[str, Any]]:
        ts_dt = now or now_utc()
        now_ts = ts_dt.timestamp()
        day_key = current_day_key(ts_dt)
        week_key = current_week_key(ts_dt)
        limit = max(1, min(100, limit))
        room_name = None

        with self._lock:
            if scope == "room":
                rc = (room_code or "").strip().upper()
                if not ROOM_RE.match(rc):
                    return HTTPStatus.BAD_REQUEST, {"error": "invalid room_code"}
                room_row = self.conn.execute("SELECT room_name FROM rooms WHERE room_code = ?", (rc,)).fetchone()
                if room_row is None:
                    return HTTPStatus.NOT_FOUND, {"error": "房间不存在"}
                room_name = room_row["room_name"]
                where_clause = "p.room_code = ?"
                where_params: list[Any] = [rc]
            else:
                where_clause = "p.share_global = 1"
                where_params = []

            if period == "week":
                query = f"""
                    SELECT p.user_uuid, p.nickname, p.level, p.total_xp, p.streak_seconds, p.status, p.last_seen_ts,
                           COALESCE(SUM(CASE WHEN d.week_key = ? THEN d.xp ELSE 0 END), 0) AS score_xp,
                           COALESCE(MAX(CASE WHEN d.week_key = ? THEN d.longest_streak ELSE 0 END), 0) AS best_streak,
                           COALESCE(SUM(CASE WHEN d.week_key = ? THEN d.perfect_parries ELSE 0 END), 0) AS parries,
                           COALESCE(SUM(CASE WHEN d.week_key = ? THEN d.critiques ELSE 0 END), 0) AS critiques
                    FROM players p
                    LEFT JOIN daily_scores d ON d.user_uuid = p.user_uuid
                    WHERE {where_clause}
                    GROUP BY p.user_uuid
                    ORDER BY score_xp DESC, p.total_xp DESC, p.last_seen_ts DESC
                    LIMIT ?
                """
                rows = self.conn.execute(query, [week_key, week_key, week_key, week_key, *where_params, limit]).fetchall()
            else:
                query = f"""
                    SELECT p.user_uuid, p.nickname, p.level, p.total_xp, p.streak_seconds, p.status, p.last_seen_ts,
                           COALESCE(d.xp, 0) AS score_xp,
                           COALESCE(d.longest_streak, 0) AS best_streak,
                           COALESCE(d.perfect_parries, 0) AS parries,
                           COALESCE(d.critiques, 0) AS critiques
                    FROM players p
                    LEFT JOIN daily_scores d ON d.user_uuid = p.user_uuid AND d.day_key = ?
                    WHERE {where_clause}
                    ORDER BY score_xp DESC, p.total_xp DESC, p.last_seen_ts DESC
                    LIMIT ?
                """
                rows = self.conn.execute(query, [day_key, *where_params, limit]).fetchall()

        entries = []
        for idx, r in enumerate(rows, start=1):
            online = (now_ts - float(r["last_seen_ts"])) <= 180
            entries.append(
                {
                    "rank": idx,
                    "user_uuid": r["user_uuid"],
                    "nickname": r["nickname"],
                    "level": int(r["level"]),
                    "title": rank_title(int(r["level"])),
                    "xp": int(r["score_xp"]),
                    "total_xp": int(r["total_xp"]),
                    "streak_seconds": int(r["streak_seconds"]) if online else 0,
                    "best_streak": int(r["best_streak"]),
                    "parries": int(r["parries"]),
                    "critiques": int(r["critiques"]),
                    "status": r["status"] if online else "offline",
                    "online": online,
                }
            )
        return HTTPStatus.OK, {
            "scope": scope,
            "period": period,
            "day_key": day_key,
            "week_key": week_key,
            "room_code": room_code.upper() if room_code else None,
            "room_name": room_name,
            "entries": entries,
        }


WEB_HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>__SITE_TITLE__</title>
<style>
  :root {
    --bg: #080c12;
    --surface: #101722;
    --surface-2: #141d2b;
    --border: rgba(255,255,255,.085);
    --border-strong: rgba(255,255,255,.16);
    --green: #2ee58d;
    --green-dim: rgba(46,229,141,.14);
    --amber: #fbbf24;
    --red: #f85151;
    --cyan: #56ccf2;
    --text: #f3f7ff;
    --muted: #8d9db6;
  }
  * { box-sizing: border-box; }
  html {
    scroll-behavior: smooth;
    background-color: #080c12;
    color-scheme: dark;
  }
  body {
    margin: 0;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Helvetica Neue", sans-serif;
    background-color: #080c12;
    background-image:
      linear-gradient(rgba(255,255,255,.026) 1px, transparent 1px),
      linear-gradient(90deg, rgba(255,255,255,.026) 1px, transparent 1px),
      radial-gradient(900px 460px at 78% -4%, rgba(46,229,141,.14), transparent 62%),
      radial-gradient(760px 420px at 14% 8%, rgba(86,204,242,.09), transparent 60%),
      linear-gradient(180deg, #0c1320 0%, #080c12 42%, #06090e 100%);
    background-size: 36px 36px, 36px 36px, 100% 100%, 100% 100%, 100% 100%;
    color: var(--text);
    line-height: 1.6;
    min-height: 100vh;
  }
  .wrap { max-width: 1040px; margin: 0 auto; padding: 0 22px 84px; }

  /* Top Nav */
  .nav {
    display: flex; align-items: center; justify-content: space-between;
    padding: 20px 0 18px; gap: 16px; flex-wrap: wrap;
    border-bottom: 1px solid rgba(255,255,255,.06);
  }
  .brand { display: flex; align-items: center; gap: 10px; font-weight: 800; font-size: 16px; letter-spacing: -.2px; text-decoration: none; color: var(--text); }
  .brand-pill { font-size: 11px; font-weight: 600; padding: 3px 9px; border-radius: 999px; background: var(--green-dim); color: var(--green); border: 1px solid rgba(46,229,141,.35); }
  .nav-links { display: flex; align-items: center; gap: 18px; flex-wrap: wrap; }
  .nav-links a.link { color: var(--muted); text-decoration: none; font-size: 13.5px; font-weight: 500; transition: color .15s; }
  .nav-links a.link:hover { color: var(--text); }

  /* Buttons */
  .btn-primary {
    display: inline-flex; align-items: center; gap: 8px;
    background: linear-gradient(95deg, #27e58b, #17b878);
    color: #05160e; font-weight: 800; font-size: 13.5px;
    padding: 10px 18px; border-radius: 11px; border: 0;
    text-decoration: none; cursor: pointer;
    box-shadow: 0 10px 28px rgba(39,229,139,.22);
    transition: transform .15s, box-shadow .15s;
  }
  .btn-primary:hover { transform: translateY(-1px); box-shadow: 0 14px 34px rgba(39,229,139,.30); }
  .btn-ghost {
    display: inline-flex; align-items: center; gap: 8px;
    background: rgba(255,255,255,.06); color: var(--text);
    border: 1px solid var(--border-strong); font-weight: 600; font-size: 13.5px;
    padding: 10px 16px; border-radius: 11px; text-decoration: none; cursor: pointer;
    transition: background .15s, border-color .15s;
  }
  .btn-ghost:hover { background: rgba(255,255,255,.10); border-color: rgba(255,255,255,.28); }

  /* Hero */
  .hero {
    display: grid; grid-template-columns: 1.25fr .95fr; gap: 32px;
    align-items: center; padding: 54px 0 42px;
  }
  .eyebrow {
    display: inline-flex; align-items: center; gap: 8px;
    font-size: 12px; font-weight: 700; color: var(--amber);
    background: rgba(251,191,36,.12); border: 1px solid rgba(251,191,36,.32);
    padding: 5px 12px; border-radius: 999px; margin-bottom: 18px;
  }
  .hero h1 {
    margin: 0 0 16px; font-size: clamp(30px, 4.4vw, 44px);
    line-height: 1.15; letter-spacing: -.8px; font-weight: 900;
  }
  .hero h1 .accent {
    background: linear-gradient(95deg, #3df29d 0%, #60d5ff 100%);
    -webkit-background-clip: text; -webkit-text-fill-color: transparent;
  }
  .hero-desc { color: var(--muted); font-size: 15.5px; margin: 0 0 24px; max-width: 540px; }
  .hero-actions { display: flex; gap: 12px; flex-wrap: wrap; align-items: center; margin-bottom: 18px; }
  .install-tip {
    display: flex; align-items: center; gap: 10px; flex-wrap: wrap;
    font-size: 12px; color: var(--muted);
    background: rgba(255,255,255,.035); border: 1px solid var(--border);
    padding: 9px 12px; border-radius: 10px; max-width: 520px;
  }
  .install-tip code {
    font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    color: #9be8c3; background: rgba(46,229,141,.08); padding: 2px 7px; border-radius: 6px; font-size: 11.5px;
  }
  .copy-mini {
    margin-left: auto; background: rgba(255,255,255,.08); color: var(--text);
    border: 1px solid var(--border); border-radius: 6px; padding: 3px 9px;
    font-size: 11px; font-weight: 600; cursor: pointer;
  }
  .copy-mini:hover { background: rgba(255,255,255,.15); }

  /* Interactive Goose Stage */
  .goose-stage {
    position: relative;
    background: radial-gradient(circle at 50% 38%, rgba(46,229,141,.14), rgba(16,23,34,.92) 68%);
    border: 1px solid var(--border-strong);
    border-radius: 22px; padding: 26px 22px 20px;
    display: flex; flex-direction: column; align-items: center;
    box-shadow: 0 24px 64px rgba(0,0,0,.45);
    user-select: none;
  }
  .goose-stage.angry {
    border-color: rgba(248,81,81,.75);
    background: radial-gradient(circle at 50% 38%, rgba(248,81,81,.22), rgba(20,14,18,.95) 68%);
    animation: shake .38s ease-in-out;
  }
  @keyframes shake {
    0%,100% { transform: translate(0,0); }
    20% { transform: translate(-7px, 2px); }
    40% { transform: translate(7px, -2px); }
    60% { transform: translate(-5px, 1px); }
    80% { transform: translate(5px, -1px); }
  }
  .speech-bubble {
    min-height: 36px; display: inline-flex; align-items: center; justify-content: center;
    padding: 7px 14px; border-radius: 999px; font-size: 12.5px; font-weight: 700;
    background: rgba(255,255,255,.08); border: 1px solid var(--border);
    color: var(--text); margin-bottom: 10px; text-align: center;
    transition: background .2s, border-color .2s;
  }
  .goose-stage.angry .speech-bubble {
    background: rgba(248,81,81,.22); border-color: rgba(248,81,81,.65); color: #ffb4b4;
  }
  #gooseSvg { width: 210px; height: 210px; cursor: pointer; filter: drop-shadow(0 16px 26px rgba(0,0,0,.4)); }
  .stage-hint {
    margin-top: 8px; font-size: 11.5px; color: var(--muted);
    display: flex; gap: 14px; align-items: center; flex-wrap: wrap; justify-content: center;
  }
  .stat-strip {
    display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; width: 100%; margin-top: 16px;
  }
  .mini-stat {
    background: rgba(255,255,255,.04); border: 1px solid var(--border);
    border-radius: 12px; padding: 9px 10px; text-align: center;
  }
  .mini-stat b { display: block; font-size: 15px; color: var(--green); }
  .mini-stat span { font-size: 11px; color: var(--muted); }

  /* Sections */
  section { margin-top: 56px; }
  .sec-head { display: flex; justify-content: space-between; align-items: flex-end; gap: 16px; flex-wrap: wrap; margin-bottom: 20px; }
  .sec-head h2 { margin: 0; font-size: 23px; font-weight: 850; letter-spacing: -.3px; }
  .sec-head p { margin: 6px 0 0; color: var(--muted); font-size: 13.5px; }

  /* Origin 3-col cards */
  .origin-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; }
  .info-card {
    background: var(--surface); border: 1px solid var(--border);
    border-radius: 16px; padding: 20px;
  }
  .info-num { font-size: 11px; font-weight: 800; color: var(--green); letter-spacing: 1px; margin-bottom: 8px; }
  .info-card h3 { margin: 0 0 8px; font-size: 15.5px; font-weight: 800; }
  .info-card p { margin: 0; font-size: 13px; color: var(--muted); }

  /* Gameplay 6-col Bento */
  .play-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; }
  .play-card {
    background: linear-gradient(180deg, rgba(255,255,255,.04), rgba(255,255,255,.02));
    border: 1px solid var(--border); border-radius: 16px; padding: 18px;
    transition: border-color .18s, transform .18s;
  }
  .play-card:hover { border-color: rgba(46,229,141,.42); transform: translateY(-2px); }
  .play-icon { font-size: 22px; margin-bottom: 8px; }
  .play-card h3 { margin: 0 0 6px; font-size: 15px; font-weight: 800; }
  .play-card p { margin: 0; font-size: 12.8px; color: var(--muted); }
  .tag-row { display: flex; gap: 6px; flex-wrap: wrap; margin-top: 10px; }
  .tag { font-size: 10.5px; font-weight: 600; padding: 2px 8px; border-radius: 999px; background: rgba(255,255,255,.06); color: #c7d5ea; }

  /* Leaderboard */
  .controls { display: flex; gap: 10px; flex-wrap: wrap; align-items: center; margin-bottom: 14px; }
  .tab {
    background: rgba(255,255,255,.06); color: var(--text);
    border: 1px solid var(--border); padding: 8px 15px; border-radius: 999px;
    font-size: 13px; font-weight: 600; cursor: pointer;
  }
  .tab.active { background: var(--green-dim); border-color: rgba(46,229,141,.65); color: var(--green); }
  .room-input {
    background: rgba(255,255,255,.06); border: 1px solid var(--border);
    color: var(--text); padding: 8px 13px; border-radius: 999px;
    font-size: 13px; width: 185px; outline: none;
  }
  .room-input:focus { border-color: rgba(46,229,141,.65); }
  .board-card {
    background: var(--surface); border: 1px solid var(--border-strong);
    border-radius: 18px; overflow: hidden; box-shadow: 0 18px 50px rgba(0,0,0,.35);
  }
  .board-meta {
    display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px;
    padding: 13px 18px; background: rgba(255,255,255,.025);
    border-bottom: 1px solid rgba(255,255,255,.06); font-size: 12.5px; color: var(--muted);
  }
  .live-dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; background: var(--green); box-shadow: 0 0 8px var(--green); margin-right: 6px; }
  table { width: 100%; border-collapse: collapse; }
  th, td { padding: 14px 18px; text-align: left; border-bottom: 1px solid rgba(255,255,255,.055); font-size: 14px; }
  th { color: var(--muted); font-size: 11.5px; font-weight: 700; letter-spacing: .5px; text-transform: uppercase; }
  tr:last-child td { border-bottom: 0; }
  .rank { font-weight: 800; font-variant-numeric: tabular-nums; width: 52px; }
  .rank.top { color: var(--amber); }
  .badge { display: inline-block; font-size: 11px; padding: 2px 8px; border-radius: 999px; background: rgba(251,191,36,.15); color: #fcd34d; margin-left: 7px; font-weight: 600; }
  .dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 6px; }
  .dot.good { background: var(--green); box-shadow: 0 0 8px var(--green); }
  .dot.warning { background: var(--amber); }
  .dot.critical { background: var(--red); box-shadow: 0 0 8px var(--red); }
  .dot.offline, .dot.sleeping, .dot.truce { background: #64748b; }
  .xp { font-weight: 800; color: var(--green); font-variant-numeric: tabular-nums; }
  .empty-box { text-align: center; padding: 44px 20px; color: var(--muted); }
  .empty-box strong { display: block; color: var(--text); font-size: 15px; margin-bottom: 8px; }
  .steps-inline { display: flex; gap: 10px; justify-content: center; flex-wrap: wrap; margin-top: 14px; font-size: 12px; }
  .steps-inline span { background: rgba(255,255,255,.05); border: 1px solid var(--border); padding: 6px 12px; border-radius: 999px; color: #c7d5ea; }

  footer {
    margin-top: 64px; padding-top: 24px; border-top: 1px solid rgba(255,255,255,.07);
    display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 12px;
    font-size: 12.5px; color: var(--muted);
  }
  footer a { color: #b8c9e2; text-decoration: none; }
  footer a:hover { color: var(--green); }

  @media (max-width: 860px) {
    .hero { grid-template-columns: 1fr; padding-top: 32px; }
    .origin-grid, .play-grid { grid-template-columns: 1fr; }
    th:nth-child(4), td:nth-child(4), th:nth-child(5), td:nth-child(5) { display: none; }
  }
</style>
</head>
<body>
<div class="wrap">
  <nav class="nav">
    <a class="brand" href="#top">
      <span>🦢 HonkSpine · 大鹅督察</span>
      <span class="brand-pill">macOS &amp; Windows · 100% 本地视觉</span>
    </a>
    <div class="nav-links">
      <a class="link" href="#origin">为什么做它</a>
      <a class="link" href="#gameplay">核心玩法</a>
      <a class="link" href="#leaderboard">实时天梯</a>
      <a class="link" href="https://github.com/crazyooo/HonkSpine" target="_blank" rel="noopener">GitHub</a>
      <a class="btn-primary" href="__DOWNLOAD_URL__" target="_blank" rel="noopener">⬇ 下载 macOS / Win 版</a>
    </div>
  </nav>

  <!-- Hero -->
  <section class="hero" id="top" style="margin-top:0">
    <div>
      <div class="eyebrow">⚡ 把“别驼背”变成一款会上瘾的桌面养成小游戏</div>
      <h1>别再当电脑前的碳基大虾。<br><span class="accent">养一只活眼盯你坐直的大鹅。</span></h1>
      <p class="hero-desc">
        支持 <strong>macOS（纯原生 Swift + Apple Vision）</strong> 与 <strong>Windows（Electron + 本地离线 MediaPipe）</strong> 双端桌面应用——
        <strong>画面 100% 留在本机内存、绝不上传</strong>。你腰板挺直它给你攒 XP 戴皇冠，你一驼背它直接全屏红光震屏 + 中文毒舌语音暴击！
      </p>
      <div class="hero-actions">
        <a class="btn-primary" href="__DOWNLOAD_URL__" target="_blank" rel="noopener">⬇ 免费下载 macOS / Windows 成品</a>
        <a class="btn-ghost" href="#leaderboard">🏆 围观实时脊柱天梯</a>
      </div>
      <div class="install-tip">
        <span>macOS 首次放行（Win 直接双击 exe）：</span>
        <code id="cmdText">xattr -cr /Applications/HonkSpine.app</code>
        <button class="copy-mini" id="copyCmd">复制</button>
      </div>
    </div>

    <!-- Interactive Live-Eyed Goose -->
    <div class="goose-stage" id="gooseStage">
      <div class="speech-bubble" id="gooseBubble">👀 别乱晃鼠标了，你现在腰挺直了吗？</div>
      <svg id="gooseSvg" viewBox="0 0 140 140" aria-label="互动活眼大鹅">
        <ellipse cx="70" cy="126" rx="36" ry="6" fill="rgba(0,0,0,0.34)" />
        <!-- Feet -->
        <path d="M54 110 L54 121 L46 124 L66 124 L60 118 L60 110 Z" fill="#fa8f29" stroke="#262b32" stroke-width="2.6" stroke-linejoin="round"/>
        <path d="M80 110 L80 121 L72 124 L92 124 L86 118 L86 110 Z" fill="#fa8f29" stroke="#262b32" stroke-width="2.6" stroke-linejoin="round"/>
        <!-- Body -->
        <ellipse cx="70" cy="93" rx="38" ry="25" fill="#fdfaf0" stroke="#262b32" stroke-width="3.4"/>
        <!-- Wings -->
        <path d="M35 82 Q22 96 42 108 Q50 100 46 86 Z" fill="#e6e6d6" stroke="#262b32" stroke-width="2.4" stroke-linejoin="round"/>
        <path d="M105 82 Q118 96 98 108 Q90 100 94 86 Z" fill="#e6e6d6" stroke="#262b32" stroke-width="2.4" stroke-linejoin="round"/>
        <!-- Neck -->
        <rect x="52" y="48" width="36" height="34" rx="14" fill="#fdfaf0"/>
        <path d="M53 54 L52 77 M87 54 L88 77" stroke="#262b32" stroke-width="3.4" stroke-linecap="round"/>
        <!-- Bowtie -->
        <polygon points="70,76 55,69 55,83" fill="#1f7361" stroke="#262b32" stroke-width="2" stroke-linejoin="round"/>
        <polygon points="70,76 85,69 85,83" fill="#1f7361" stroke="#262b32" stroke-width="2" stroke-linejoin="round"/>
        <circle cx="70" cy="76" r="3.6" fill="#fcbe38"/>
        <!-- Head -->
        <ellipse cx="70" cy="45" rx="32" ry="27" fill="#fdfaf0" stroke="#262b32" stroke-width="3.4"/>
        <!-- Crown -->
        <polygon points="54,20 52,5 63,12 70,3 77,12 88,5 86,20" fill="#ffcc2e" stroke="#262b32" stroke-width="2.2" stroke-linejoin="round"/>
        <!-- Blush -->
        <ellipse cx="48" cy="50" rx="6" ry="3.5" fill="rgba(250,145,120,0.52)"/>
        <ellipse cx="92" cy="50" rx="6" ry="3.5" fill="rgba(250,145,120,0.52)"/>
        <!-- Eyes -->
        <g id="eyesOpen">
          <circle cx="56" cy="40" r="10.5" fill="#fff" stroke="#262b32" stroke-width="2.4"/>
          <circle cx="84" cy="40" r="10.5" fill="#fff" stroke="#262b32" stroke-width="2.4"/>
          <g id="pupilL"><circle cx="56" cy="40" r="5.3" fill="#262b32"/><circle cx="54" cy="37.5" r="1.8" fill="#fff"/></g>
          <g id="pupilR"><circle cx="84" cy="40" r="5.3" fill="#262b32"/><circle cx="82" cy="37.5" r="1.8" fill="#fff"/></g>
        </g>
        <g id="eyesBlink" style="display:none">
          <line x1="47" y1="40" x2="65" y2="40" stroke="#262b32" stroke-width="2.8" stroke-linecap="round"/>
          <line x1="75" y1="40" x2="93" y2="40" stroke="#262b32" stroke-width="2.8" stroke-linecap="round"/>
        </g>
        <g id="angryBrows" style="display:none">
          <line x1="46" y1="29" x2="64" y2="35" stroke="#262b32" stroke-width="3.4" stroke-linecap="round"/>
          <line x1="94" y1="29" x2="76" y2="35" stroke="#262b32" stroke-width="3.4" stroke-linecap="round"/>
          <line x1="99" y1="14" x2="108" y2="8" stroke="#f85151" stroke-width="3.2" stroke-linecap="round"/>
          <line x1="105" y1="24" x2="115" y2="21" stroke="#f85151" stroke-width="3.2" stroke-linecap="round"/>
        </g>
        <!-- Beak -->
        <g id="beakCalm">
          <rect x="57" y="50" width="26" height="11" rx="5.5" fill="#fa8f29" stroke="#262b32" stroke-width="2.6"/>
          <circle cx="66" cy="54.5" r="1.2" fill="#262b32"/>
          <circle cx="74" cy="54.5" r="1.2" fill="#262b32"/>
        </g>
        <g id="beakHonk" style="display:none">
          <ellipse cx="70" cy="58" rx="12" ry="8.5" fill="#c7282e" stroke="#262b32" stroke-width="2.6"/>
          <rect x="56" y="46" width="28" height="9" rx="4.5" fill="#fa8f29" stroke="#262b32" stroke-width="2.4"/>
        </g>
      </svg>
      <div class="stage-hint">
        <span>👆 晃晃鼠标看它盯你 · 点一下大鹅试试暴击</span>
      </div>
      <div class="stat-strip">
        <div class="mini-stat"><b id="statPlayers">—</b><span>今日上榜人数</span></div>
        <div class="mini-stat"><b id="statOnline">—</b><span>此刻在线挺直</span></div>
        <div class="mini-stat"><b>0 帧</b><span>画面上传云端</span></div>
      </div>
    </div>
  </section>

  <!-- Origin / Why -->
  <section id="origin">
    <div class="sec-head">
      <div>
        <h2>为什么做「大鹅督察」？</h2>
        <p>我们都下载过坐姿提醒软件，也都在第 3 天嫌它烦直接卸载了。</p>
      </div>
    </div>
    <div class="origin-grid">
      <div class="info-card">
        <div class="info-num">01 / 反劝退设计</div>
        <h3>把“被催命”改成“挂机养成 + 招架反杀”</h3>
        <p>传统软件只在你做错时弹窗骂人，很快就会被 Cmd+Q。大鹅督察让你 90% 的时间静默攒 XP 升段位穿装备，把偶尔驼背变成“炸弹倒计时里极限招架”的小爽感。</p>
      </div>
      <div class="info-card">
        <div class="info-num">02 / 隐私与防社死底线</div>
        <h3>100% 本地神经网络，开麦秒灭绿灯</h3>
        <p>纯 Swift + Apple Vision 在本机内存中分析人脸与骨架，联网仅同步几十字节纯数值 XP。系统任一麦克风开麦立刻释放摄像头灭绿灯，默认仅耳机发声绝不外放社死。</p>
      </div>
      <div class="info-card">
        <div class="info-num">03 / 真实多屏工位友好</div>
        <h3>不盯着 MacBook 也能精准抓驼背</h3>
        <p>针对「MacBook 放侧边、平时看外接大屏」的真实桌面，提供正对镜头 + 正常看屏两步标定与多场景存档，采用抗侧头透视畸变算法，在双屏间自由转头绝不误报。</p>
      </div>
    </div>
  </section>

  <!-- Gameplay -->
  <section id="gameplay">
    <div class="sec-head">
      <div>
        <h2>核心玩法一览</h2>
        <p>不是严肃的医疗仪器，是一只陪你敲代码、写方案、顺手护住颈椎的电子监工。</p>
      </div>
    </div>
    <div class="play-grid">
      <div class="play-card">
        <div class="play-icon">👀</div>
        <h3>活眼追视 & 摸鱼互动</h3>
        <p>大鹅两只眼睛 30fps 跟着你全屏鼠标指针滴溜溜转。鼠标来回轻撸会眯笑眼冒粉色爱心，双击狂戳会炸毛红温 `HONK!` 怼你。</p>
        <div class="tag-row"><span class="tag">实时盯鼠标</span><span class="tag">轻撸冒爱心</span><span class="tag">右键菜单</span></div>
      </div>
      <div class="play-card">
        <div class="play-icon">💣</div>
        <h3>预警拆弹 & 极限招架</h3>
        <p>持续驼背前 10 秒静默宽限，10~25 秒大鹅头顶挂起跳动炸弹倒计时；在爆炸前一把坐直稳住 2 秒，触发金色 <strong>PERFECT PARRY</strong>！</p>
        <div class="tag-row"><span class="tag">护心流缓冲</span><span class="tag">防点头刷分</span></div>
      </div>
      <div class="play-card">
        <div class="play-icon">🔥</div>
        <h3>全屏震屏 & 贿赂大鹅</h3>
        <p>超过 25 秒直接铺开多屏猩红震动警报 + 触控板马达脉冲 + 中文语音暴击。挺直 2 秒充能弹飞大鹅，或者花 10 XP 贿赂它放你摸鱼 5 分钟。</p>
        <div class="tag-row"><span class="tag">全屏/角落可切</span><span class="tag">支持自定义语音包</span></div>
      </div>
      <div class="play-card">
        <div class="play-icon">👑</div>
        <h3>连击穿装备 → 驼背掉装备</h3>
        <p>每挺直 6 秒获得 +1 XP。连续挺直 5 分钟自动戴炫酷黑墨镜、15 分钟戴黄金皇冠、30 分钟亮旋转护颈圣光环——吃一次暴击全震掉！</p>
        <div class="tag-row"><span class="tag">6 阶脊柱段位</span><span class="tag">今日 vs 昨日同期</span></div>
      </div>
      <div class="play-card">
        <div class="play-icon">🧘</div>
        <h3>15 秒颈椎操 QTE (+100 XP)</h3>
        <p>连坐 45 分钟大鹅主动邀你做操：任意侧歪头 → 反方向歪头 → 抬头舒展三连动，摄像头实时判定，通关直领 100 XP 奖励。</p>
        <div class="tag-row"><span class="tag">人脸+肩颈骨架</span><span class="tag">缩脖/高低肩检测</span></div>
      </div>
      <div class="play-card">
        <div class="play-icon">👯</div>
        <h3>好友房 PK & 隔空嘎 TA</h3>
        <p>免注册 1 秒上榜！生成 6 位口令（如 <code>GOOSE-8848</code>）拉群里朋友同房卷脊柱，看到谁正在挨暴击，点「📣」隔空嘎醒对方电脑上的大鹅。</p>
        <div class="tag-row"><span class="tag">全服日/周榜</span><span class="tag">零注册上榜</span></div>
      </div>
    </div>
  </section>

  <!-- Live Leaderboard -->
  <section id="leaderboard">
    <div class="sec-head">
      <div>
        <h2>🏆 实时脊柱天梯</h2>
        <p>客户端已默认直连本站，打开「联机」填个昵称坐直 6 秒即可上榜（每 20 秒自动刷新）。</p>
      </div>
    </div>
    <div class="controls">
      <button class="tab active" data-period="today">今日榜</button>
      <button class="tab" data-period="week">本周榜</button>
      <input class="room-input" id="roomCode" placeholder="输入好友房码如 GOOSE-8848" />
      <button class="tab" id="roomBtn">查看好友房</button>
      <button class="tab" id="globalBtn" style="display:none">返回全服榜</button>
    </div>
    <div class="board-card">
      <div class="board-meta">
        <span id="meta"><span class="live-dot"></span>正在连接实时榜单…</span>
        <span>坐直 6 秒 = +1 XP · 颈椎操通关 = +100 XP</span>
      </div>
      <table>
        <thead><tr><th>#</th><th>大鹅宿主</th><th>实时状态</th><th>当前连击</th><th>极限招架</th><th>XP</th></tr></thead>
        <tbody id="rows"><tr><td colspan="6" class="empty-box">加载实时榜单中…</td></tr></tbody>
      </table>
    </div>
  </section>

  <footer>
    <div>🦢 <strong>HonkSpine</strong> · Open-source macOS &amp; Windows Posture Pet Game (MIT) · Powered by <a href="https://crazymaxcode.com" target="_blank" rel="noopener">crazymaxcode.com</a></div>
    <div>
      <a href="https://github.com/crazyooo/HonkSpine" target="_blank" rel="noopener">GitHub 源码</a> ·
      <a href="__DOWNLOAD_URL__" target="_blank" rel="noopener">最新 Release 下载</a>
    </div>
  </footer>
</div>

<script>
// 1. Live eye tracking + click-to-honk interactive SVG goose
const gooseStage = document.getElementById('gooseStage');
const gooseSvg = document.getElementById('gooseSvg');
const pupilL = document.getElementById('pupilL');
const pupilR = document.getElementById('pupilR');
const eyesOpen = document.getElementById('eyesOpen');
const eyesBlink = document.getElementById('eyesBlink');
const angryBrows = document.getElementById('angryBrows');
const beakCalm = document.getElementById('beakCalm');
const beakHonk = document.getElementById('beakHonk');
const gooseBubble = document.getElementById('gooseBubble');

const honkLines = [
  '嘎！！你这脖子是要凑进去帮 CPU 散热吗？！',
  '这位同学，你的腰下班了吗？快坐直！',
  '再低两厘米，下巴都能替你敲空格了！',
  '颈椎正在申请离职，请立刻批准它挺直！',
  '骨科医生已经在收藏夹里给你留床位了！'
];
let angryTimer = null;

window.addEventListener('mousemove', (e) => {
  const rect = gooseSvg.getBoundingClientRect();
  const cx = rect.left + rect.width / 2;
  const cy = rect.top + rect.height * 0.34;
  const dx = e.clientX - cx;
  const dy = e.clientY - cy;
  const dist = Math.hypot(dx, dy) || 1;
  const scale = Math.min(1, dist / 260);
  const ox = (dx / dist) * 4.3 * scale;
  const oy = (dy / dist) * 4.3 * scale;
  pupilL.setAttribute('transform', `translate(${ox.toFixed(2)}, ${oy.toFixed(2)})`);
  pupilR.setAttribute('transform', `translate(${ox.toFixed(2)}, ${oy.toFixed(2)})`);
});

setInterval(() => {
  if (gooseStage.classList.contains('angry')) return;
  eyesOpen.style.display = 'none';
  eyesBlink.style.display = 'block';
  setTimeout(() => {
    eyesOpen.style.display = 'block';
    eyesBlink.style.display = 'none';
  }, 140);
}, 4200);

gooseSvg.addEventListener('click', () => {
  clearTimeout(angryTimer);
  gooseStage.classList.remove('angry');
  void gooseStage.offsetWidth;
  gooseStage.classList.add('angry');
  angryBrows.style.display = 'block';
  beakCalm.style.display = 'none';
  beakHonk.style.display = 'block';
  gooseBubble.textContent = '📣 ' + honkLines[Math.floor(Math.random() * honkLines.length)];
  angryTimer = setTimeout(() => {
    gooseStage.classList.remove('angry');
    angryBrows.style.display = 'none';
    beakCalm.style.display = 'block';
    beakHonk.style.display = 'none';
    gooseBubble.textContent = '👀 漂亮，现在把腰挺直下载客户端吧！';
  }, 2400);
});

// Copy install command
document.getElementById('copyCmd').onclick = async () => {
  const btn = document.getElementById('copyCmd');
  try {
    await navigator.clipboard.writeText(document.getElementById('cmdText').textContent);
    btn.textContent = '已复制 ✓';
    setTimeout(() => btn.textContent = '复制', 1800);
  } catch { btn.textContent = '请手动复制'; }
};

// 2. Live leaderboard loader
let period = 'today', scope = 'global', roomCode = '';
const statusMap = {good:'挺直中', warning:'大鹅警觉', critical:'挨暴击中', truce:'休战摸鱼', sleeping:'休眠', offline:'离线'};
function escapeHtml(s){ return String(s).replace(/[&<>"']/g, m => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m])); }

async function load() {
  const qs = new URLSearchParams({scope, period});
  if (scope === 'room' && roomCode) qs.set('room_code', roomCode);
  const tbody = document.getElementById('rows');
  try {
    const res = await fetch('/api/v1/leaderboard?' + qs.toString());
    const data = await res.json();
    if (!res.ok) {
      tbody.innerHTML = `<tr><td colspan="6" class="empty-box"><strong>${escapeHtml(data.error || '加载失败')}</strong>请检查房间码或稍后重试</td></tr>`;
      return;
    }
    const onlineCount = data.entries.filter(e => e.online).length;
    if (scope === 'global' && period === 'today') {
      document.getElementById('statPlayers').textContent = data.entries.length + ' 人';
      document.getElementById('statOnline').textContent = onlineCount + ' 人';
    }
    document.getElementById('meta').innerHTML =
      `<span class="live-dot"></span>` +
      (scope === 'room' ? `好友房「${escapeHtml(data.room_name || roomCode)}」(${escapeHtml(data.room_code)})` : '🌍 全服公开榜') +
      ` · ${period === 'today' ? data.day_key : data.week_key} · 共 ${data.entries.length} 人（${onlineCount} 人在线）`;

    if (!data.entries.length) {
      tbody.innerHTML = `
        <tr><td colspan="6" class="empty-box">
          <strong>🏆 榜首虚位以待，成为今天第一个挺直的人！</strong>
          打开 macOS / Windows 客户端，3 步就能直接冲上全服第 1 名：
          <div class="steps-inline">
            <span>① 下载并打开 HonkSpine</span>
            <span>② 指挥台右下角切「联机」填昵称</span>
            <span>③ 坐直 6 秒自动同步登榜</span>
          </div>
        </td></tr>`;
      return;
    }
    tbody.innerHTML = data.entries.map(e => `
      <tr>
        <td class="rank ${e.rank <= 3 ? 'top' : ''}">#${e.rank}</td>
        <td><strong>${escapeHtml(e.nickname)}</strong><span class="badge">Lv.${e.level} ${escapeHtml(e.title)}</span></td>
        <td><span class="dot ${e.status}"></span>${statusMap[e.status] || e.status}</td>
        <td>${Math.floor(e.streak_seconds / 60)}m</td>
        <td>${e.parries}</td>
        <td class="xp">${e.xp} XP</td>
      </tr>
    `).join('');
  } catch {
    tbody.innerHTML = '<tr><td colspan="6" class="empty-box">暂时连不上服务器，请稍后刷新</td></tr>';
  }
}

document.querySelectorAll('.tab[data-period]').forEach(btn => btn.onclick = () => {
  document.querySelectorAll('.tab[data-period]').forEach(b => b.classList.remove('active'));
  btn.classList.add('active'); period = btn.dataset.period; load();
});
document.getElementById('roomBtn').onclick = () => {
  const val = document.getElementById('roomCode').value.trim().toUpperCase();
  if (!val) return;
  scope = 'room'; roomCode = val;
  document.getElementById('globalBtn').style.display = 'inline-block';
  load();
};
document.getElementById('roomCode').addEventListener('keydown', (e) => {
  if (e.key === 'Enter') document.getElementById('roomBtn').click();
});
document.getElementById('globalBtn').onclick = () => {
  scope = 'global'; roomCode = '';
  document.getElementById('globalBtn').style.display = 'none';
  load();
};
load(); setInterval(load, 20000);
</script>
</body>
</html>
"""


def make_handler(db: HonkDB):
    rendered_html = (
        WEB_HTML.replace("__SITE_TITLE__", SITE_TITLE)
        .replace("__DOWNLOAD_URL__", DOWNLOAD_URL)
        .encode("utf-8")
    )

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args: Any) -> None:
            if os.environ.get("HONK_QUIET") != "1":
                super().log_message(fmt, *args)

        def _send_json(self, status: int, body: dict[str, Any]) -> None:
            raw = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(int(status))
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.end_headers()
            self.wfile.write(raw)

        def _read_json(self) -> dict[str, Any] | None:
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 65536:
                    return None
                return json.loads(self.rfile.read(length).decode("utf-8"))
            except Exception:
                return None

        def do_OPTIONS(self) -> None:
            self.send_response(HTTPStatus.NO_CONTENT)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.end_headers()

        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            if parsed.path in ("/", "/index.html"):
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(rendered_html)))
                self.end_headers()
                self.wfile.write(rendered_html)
                return
            if parsed.path == "/healthz":
                self._send_json(HTTPStatus.OK, {"ok": True, "service": "honkspine-server"})
                return
            if parsed.path == "/api/v1/leaderboard":
                qs = parse_qs(parsed.query)
                scope = (qs.get("scope", ["global"])[0] or "global").lower()
                period = (qs.get("period", ["today"])[0] or "today").lower()
                room_code = qs.get("room_code", [None])[0]
                try:
                    limit = int(qs.get("limit", ["50"])[0])
                except ValueError:
                    limit = 50
                status, data = db.leaderboard(scope=scope, period=period, room_code=room_code, limit=limit)
                self._send_json(status, data)
                return
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "not found"})

        def do_POST(self) -> None:
            parsed = urlparse(self.path)
            payload = self._read_json()
            if payload is None or not isinstance(payload, dict):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid json body"})
                return
            if parsed.path == "/api/v1/heartbeat":
                status, data = db.heartbeat(payload)
                self._send_json(status, data)
            elif parsed.path == "/api/v1/rooms":
                status, data = db.create_room(payload)
                self._send_json(status, data)
            elif parsed.path == "/api/v1/rooms/join":
                status, data = db.join_room(payload)
                self._send_json(status, data)
            elif parsed.path == "/api/v1/rooms/leave":
                status, data = db.leave_room(payload)
                self._send_json(status, data)
            elif parsed.path == "/api/v1/poke":
                status, data = db.poke(payload)
                self._send_json(status, data)
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "not found"})

    return Handler


def main() -> None:
    host = os.environ.get("HONK_HOST", "0.0.0.0")
    port = int(os.environ.get("PORT", "8787"))
    db_path = os.environ.get("HONK_DB_PATH", str(Path(__file__).resolve().parent / "data" / "honkspine.db"))
    db = HonkDB(db_path)
    server = ThreadingHTTPServer((host, port), make_handler(db))
    print(f"HonkSpine server listening on http://{host}:{port} (db={db_path})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        db.close()


if __name__ == "__main__":
    main()
