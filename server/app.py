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
DOWNLOAD_URL = os.environ.get("HONK_DOWNLOAD_URL", "https://github.com/crazyooo/HonkSpine")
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
    --bg: #0b0f16; --card: #121926; --border: rgba(255,255,255,.09);
    --green: #2ee58d; --amber: #fbbf24; --red: #f85151; --text: #f3f7ff; --muted: #8b9bb4;
  }
  * { box-sizing: border-box; }
  body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif; background: radial-gradient(circle at top, #142233 0%, var(--bg) 55%); color: var(--text); min-height: 100vh; }
  .wrap { max-width: 820px; margin: 0 auto; padding: 36px 20px 64px; }
  header { display: flex; justify-content: space-between; align-items: center; gap: 16px; flex-wrap: wrap; margin-bottom: 24px; }
  h1 { margin: 0; font-size: 26px; letter-spacing: -.3px; }
  .sub { color: var(--muted); font-size: 13px; margin-top: 6px; }
  .btn { background: linear-gradient(90deg,#24df84,#16b877); color: #06130d; font-weight: 700; text-decoration: none; padding: 10px 16px; border-radius: 10px; font-size: 13px; border: 0; cursor: pointer; }
  .controls { display: flex; gap: 10px; flex-wrap: wrap; align-items: center; margin-bottom: 18px; }
  .tab { background: rgba(255,255,255,.06); color: var(--text); border: 1px solid var(--border); padding: 8px 14px; border-radius: 999px; font-size: 13px; font-weight: 600; cursor: pointer; }
  .tab.active { background: rgba(46,229,141,.18); border-color: rgba(46,229,141,.65); color: var(--green); }
  .room-input { background: rgba(255,255,255,.06); border: 1px solid var(--border); color: var(--text); padding: 8px 12px; border-radius: 999px; font-size: 13px; width: 155px; outline: none; }
  .card { background: var(--card); border: 1px solid var(--border); border-radius: 16px; overflow: hidden; box-shadow: 0 18px 50px rgba(0,0,0,.35); }
  table { width: 100%; border-collapse: collapse; }
  th, td { padding: 14px 16px; text-align: left; border-bottom: 1px solid rgba(255,255,255,.06); font-size: 14px; }
  th { color: var(--muted); font-size: 12px; font-weight: 600; text-transform: uppercase; }
  tr:last-child td { border-bottom: 0; }
  .rank { font-weight: 800; font-variant-numeric: tabular-nums; width: 52px; }
  .rank.top { color: var(--amber); }
  .badge { display: inline-block; font-size: 11px; padding: 2px 8px; border-radius: 999px; background: rgba(251,191,36,.16); color: #fcd34d; margin-left: 6px; font-weight: 600; }
  .dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 6px; }
  .dot.good { background: var(--green); box-shadow: 0 0 8px var(--green); }
  .dot.warning { background: var(--amber); }
  .dot.critical { background: var(--red); box-shadow: 0 0 8px var(--red); }
  .dot.offline, .dot.sleeping, .dot.truce { background: #64748b; }
  .xp { font-weight: 800; color: var(--green); font-variant-numeric: tabular-nums; }
  .empty { text-align: center; padding: 48px 20px; color: var(--muted); }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div>
      <h1>🦢 __SITE_TITLE__</h1>
      <div class="sub" id="meta">100% 本地视觉检测 · 仅同步纯数值 XP · 实时刷新</div>
    </div>
    <a class="btn" href="__DOWNLOAD_URL__" target="_blank" rel="noopener">下载 macOS 大鹅督察</a>
  </header>
  <div class="controls">
    <button class="tab active" data-period="today">今日榜</button>
    <button class="tab" data-period="week">本周榜</button>
    <input class="room-input" id="roomCode" placeholder="输入房间码如 GOOSE-8848" />
    <button class="tab" id="roomBtn">查看好友房</button>
    <button class="tab" id="globalBtn" style="display:none">返回全服榜</button>
  </div>
  <div class="card">
    <table>
      <thead><tr><th>#</th><th>大鹅宿主</th><th>状态</th><th>连击</th><th>招架</th><th>XP</th></tr></thead>
      <tbody id="rows"><tr><td colspan="6" class="empty">加载实时榜单中…</td></tr></tbody>
    </table>
  </div>
</div>
<script>
let period = 'today', scope = 'global', roomCode = '';
const statusMap = {good:'挺直中', warning:'大鹅警觉', critical:'挨暴击中', truce:'休战摸鱼', sleeping:'休眠', offline:'离线'};
async function load() {
  const qs = new URLSearchParams({scope, period});
  if (scope === 'room' && roomCode) qs.set('room_code', roomCode);
  const res = await fetch('/api/v1/leaderboard?' + qs.toString());
  const data = await res.json();
  const tbody = document.getElementById('rows');
  if (!res.ok) { tbody.innerHTML = `<tr><td colspan="6" class="empty">${data.error || '加载失败'}</td></tr>`; return; }
  document.getElementById('meta').textContent =
    (scope === 'room' ? `好友房「${data.room_name || roomCode}」(${data.room_code})` : '🌍 全服公开榜') +
    ` · ${period === 'today' ? data.day_key : data.week_key} · 共 ${data.entries.length} 人`;
  if (!data.entries.length) {
    tbody.innerHTML = '<tr><td colspan="6" class="empty">还没有人上榜，打开 HonkSpine 坐直 6 秒抢占榜首！</td></tr>';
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
}
function escapeHtml(s){ return String(s).replace(/[&<>"']/g, m => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m])); }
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
