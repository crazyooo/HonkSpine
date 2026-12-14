#!/usr/bin/env python3
"""HonkSpine lightweight online leaderboard, friend rooms, poke service & public web board.

Zero third-party dependencies: runs on Python 3.10+ stdlib + SQLite.
"""
from __future__ import annotations

import datetime as dt
import hashlib
import hmac
import html
import io
import json
import os
import random
import re
import secrets
import sqlite3
import threading
import zipfile
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

TZ_OFFSET_HOURS = int(os.environ.get("HONK_TZ_OFFSET_HOURS", "8"))
APP_TZ = dt.timezone(dt.timedelta(hours=TZ_OFFSET_HOURS))
DOWNLOAD_URL = os.environ.get("HONK_DOWNLOAD_URL", "https://github.com/crazyooo/HonkSpine/releases/latest")
SITE_TITLE = os.environ.get("HONK_SITE_TITLE", "你一驼背，它就开嘎！ · 大鹅督察 HonkSpine")
PUBLIC_URL = os.environ.get("HONK_PUBLIC_URL", "https://goose.crazymaxcode.com").rstrip("/")
WEB = Path(__file__).resolve().parent / "web"
STICKERS = json.loads((WEB / "stickers.json").read_text(encoding="utf-8"))
if not all(re.fullmatch(r"[a-z]+", key) for key in STICKERS):
    raise ValueError("Invalid sticker asset name")
# Explicit file names keep local settings, code and SQLite files out of static routes.
ASSETS = {
    "styles.css": "text/css; charset=utf-8",
    **{f"{name}.js": "text/javascript; charset=utf-8"
       for name in ("main", "game", "share", "poster", "qr")},
    "goose.svg": "image/svg+xml", "goose.png": "image/png",
    "console.png": "image/png",
    "social.png": "image/png", "favicon.svg": "image/svg+xml",
    "headline.woff2": "font/woff2", "OFL.txt": "text/plain; charset=utf-8",
    **{f"stickers/{key}.png": "image/png" for key in STICKERS},
}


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
                    share_global INTEGER NOT NULL DEFAULT 0,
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
                CREATE INDEX IF NOT EXISTS idx_room_members ON players(room_code);

                -- Carry one burst allowance per player across fast refreshes
                -- and restarts. No destructive migration of existing ledgers.
                CREATE TABLE IF NOT EXISTS score_budget (
                    user_uuid TEXT PRIMARY KEY,
                    credits REAL NOT NULL,
                    FOREIGN KEY (user_uuid) REFERENCES players(user_uuid) ON DELETE CASCADE
                );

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

    def _verify_or_register(self, user_uuid: str, token: str, nickname: str, now_ts: float, *,
                            register: bool = True) -> tuple[bool, sqlite3.Row | None]:
        row = self.conn.execute("SELECT * FROM players WHERE user_uuid = ?", (user_uuid,)).fetchone()
        th = hash_token(token)
        if row is None:
            if not register:
                return False, None
            self.conn.execute(
                """
                INSERT INTO players (user_uuid, token_hash, nickname, last_seen_ts, share_global)
                VALUES (?, ?, ?, ?, 0)
                """,
                (user_uuid, th, nickname, now_ts),
            )
            row = self.conn.execute("SELECT * FROM players WHERE user_uuid = ?", (user_uuid,)).fetchone()
            return True, row
        if not hmac.compare_digest(row["token_hash"], th):
            return False, None
        return True, row

    @staticmethod
    def _visibility(payload: dict[str, Any]) -> int | None:
        # Never opt a player in implicitly. Older clients may omit this on a
        # room change. In that case preserve their most recent explicit choice.
        if "share_global" not in payload:
            return None
        return int(payload["share_global"] is True)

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
        share_global = self._visibility(payload)
        raw_room = payload.get("room_code")
        room_code: str | None = None
        if isinstance(raw_room, str) and raw_room.strip():
            rc = raw_room.strip().upper()
            if ROOM_RE.match(rc):
                room_code = rc

        day_key = current_day_key(ts_dt)
        week_key = current_week_key(ts_dt)
        # A client may have calculated the score before the server crossed
        # midnight. Never credit that snapshot to the following day.
        if ("day_key" in payload and payload["day_key"] != day_key) or (
                "tz_offset_hours" in payload and payload["tz_offset_hours"] != TZ_OFFSET_HOURS):
            return HTTPStatus.CONFLICT, {
                "error": "结算日期已变化，请刷新后再同步",
                "day_key": day_key, "tz_offset_hours": TZ_OFFSET_HOURS,
            }

        with self._lock, self.conn:
            ok, existing = self._verify_or_register(user_uuid, token, nickname, now_ts)
            if not ok or existing is None:
                return HTTPStatus.UNAUTHORIZED, {"error": "auth_token mismatch"}

            # One stretch can award 100 XP at once. Carry at most one such
            # burst plus slack between heartbeats. A long gap still permits
            # all normal earnings (10/min + 100 every 30 min) while offline.
            rate = (10 + 100 / 30) / 60
            burst = 120.0
            if existing["last_day_key"] == day_key:
                saved = self.conn.execute(
                    "SELECT credits FROM score_budget WHERE user_uuid = ?", (user_uuid,)
                ).fetchone()
                elapsed = max(0.0, now_ts - float(existing["last_seen_ts"]))
                allowance = (float(saved[0]) if saved else burst) + elapsed * rate
                last = int(existing["last_reported_today_xp"])
                clamped_today_xp = min(today_xp, last + int(allowance + 1e-6))
                credits = min(burst, max(0.0, allowance - max(0, clamped_today_xp - last)))
            else:
                local = ts_dt.astimezone(APP_TZ)
                elapsed = local.hour * 3600 + local.minute * 60 + local.second
                clamped_today_xp = min(today_xp, int(elapsed * rate) + 250)
                credits = burst
            self.conn.execute(
                "INSERT INTO score_budget(user_uuid,credits) VALUES(?,?) "
                "ON CONFLICT(user_uuid) DO UPDATE SET credits=excluded.credits",
                (user_uuid, credits),
            )

            # Verify room exists if specified; otherwise keep None.
            if room_code is not None:
                found_room = self.conn.execute("SELECT 1 FROM rooms WHERE room_code = ?", (room_code,)).fetchone()
                if found_room is None:
                    room_code = existing["room_code"]

            self.conn.execute(
                """
                UPDATE players
                SET nickname = ?, level = ?, total_xp = ?, streak_seconds = ?, status = ?,
                    room_code = ?, share_global = COALESCE(?, share_global), last_seen_ts = ?, last_day_key = ?, last_reported_today_xp = ?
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
            "tz_offset_hours": TZ_OFFSET_HOURS,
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

        with self._lock, self.conn:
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
                return HTTPStatus.SERVICE_UNAVAILABLE, {"error": "暂时无法生成房码，请稍后重试"}
            self.conn.execute(
                "INSERT INTO rooms (room_code, room_name, creator_uuid, created_ts) VALUES (?, ?, ?, ?)",
                (code, room_name, user_uuid, now_ts),
            )
            self.conn.execute(
                "UPDATE players SET room_code=?, nickname=?, share_global=COALESCE(?,share_global) WHERE user_uuid=?",
                (code, nickname, self._visibility(payload), user_uuid),
            )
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

        with self._lock, self.conn:
            room = self.conn.execute("SELECT room_code, room_name FROM rooms WHERE room_code = ?", (room_code,)).fetchone()
            if room is None:
                return HTTPStatus.NOT_FOUND, {"error": "房间码不存在，请核对后重试"}
            ok, _ = self._verify_or_register(user_uuid, token, nickname, now_ts)
            if not ok:
                return HTTPStatus.UNAUTHORIZED, {"error": "auth_token mismatch"}
            self.conn.execute(
                "UPDATE players SET room_code=?, nickname=?, share_global=COALESCE(?,share_global) WHERE user_uuid=?",
                (room_code, nickname, self._visibility(payload), user_uuid),
            )
            self.conn.commit()
        return HTTPStatus.OK, {"ok": True, "room_code": room["room_code"], "room_name": room["room_name"]}

    def leave_room(self, payload: dict[str, Any], now: dt.datetime | None = None) -> tuple[int, dict[str, Any]]:
        now_ts = (now or now_utc()).timestamp()
        user_uuid = str(payload.get("user_uuid", "")).strip()
        token = str(payload.get("auth_token", "")).strip()
        if not UUID_RE.match(user_uuid) or len(token) < 16:
            return HTTPStatus.BAD_REQUEST, {"error": "invalid user_uuid or auth_token"}
        with self._lock, self.conn:
            ok, _ = self._verify_or_register(user_uuid, token, "大鹅宿主", now_ts, register=False)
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

        with self._lock, self.conn:
            ok, sender = self._verify_or_register(from_uuid, token, "好友", now_ts, register=False)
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

            # Do not count everyone who has ever installed the app as a player
            # today. In rooms, retain absent teammates so people can see the team.
            key = "week_key" if period == "week" else "day_key"
            value = week_key if period == "week" else day_key
            join = "LEFT JOIN" if scope == "room" else "JOIN"
            query = f"""
                WITH scores AS (
                    SELECT p.user_uuid, p.nickname, p.level, p.total_xp, p.streak_seconds, p.status, p.last_seen_ts,
                           COALESCE(SUM(d.xp), 0) AS score_xp, COALESCE(MAX(d.longest_streak), 0) AS best_streak,
                           COALESCE(SUM(d.perfect_parries), 0) AS parries, COALESCE(SUM(d.critiques), 0) AS critiques,
                           CASE WHEN p.last_seen_ts >= ? AND p.status != 'offline' THEN 1 ELSE 0 END AS is_online
                    FROM players p {join} daily_scores d ON d.user_uuid = p.user_uuid AND d.{key} = ?
                    WHERE {where_clause}
                    GROUP BY p.user_uuid
                )
                SELECT scores.*, COUNT(*) OVER () AS player_count, SUM(is_online) OVER () AS online_count,
                       SUM(CASE WHEN best_streak >= 300 THEN 1 ELSE 0 END) OVER () AS finishers
                FROM scores
                ORDER BY score_xp DESC, total_xp DESC, user_uuid ASC
                LIMIT ?
            """
            rows = self.conn.execute(query, [now_ts - 180, value, *where_params, limit]).fetchall()

        entries = []
        for idx, r in enumerate(rows, start=1):
            online = bool(r["is_online"])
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
            "tz_offset_hours": TZ_OFFSET_HOURS,
            "room_code": room_code.upper() if room_code else None,
            "room_name": room_name,
            "player_count": rows[0]["player_count"] if rows else 0,
            "online_count": rows[0]["online_count"] if rows else 0,
            "finishers": rows[0]["finishers"] if rows else 0,
            "entries": entries,
        }


def make_handler(db: HonkDB):
    template = (WEB / "index.html").read_text(encoding="utf-8")
    paths = {"/" + name: (mime, (WEB / name).read_bytes()) for name, mime in ASSETS.items()}
    pack = io.BytesIO()
    with zipfile.ZipFile(pack, "w") as archive:
        for name in STICKERS:
            archive.writestr(zipfile.ZipInfo("HonkSpine-" + name + ".png"), paths[f"/stickers/{name}.png"][1])
    paths["/HonkSpine-stickers.zip"] = ("application/zip", pack.getvalue())
    configured = {
        "SITE_TITLE": html.escape(SITE_TITLE),
        "DOWNLOAD_URL": html.escape(DOWNLOAD_URL),
        "PUBLIC_URL": html.escape(PUBLIC_URL),
        "GOOSE_ART": (WEB / "goose.svg").read_text(encoding="utf-8"),
        "STICKERS": "".join(
            f'<a href="/stickers/{key}.png" download="HonkSpine-{key}.png" aria-label="保存表情 · {html.escape(label)}">'
            f'<img src="/stickers/{key}.png" alt="{html.escape(label)}" width="512" height="512"></a>'
            for key, label in STICKERS.items()
        ),
    }
    rendered_html = re.sub(r"__(SITE_TITLE|DOWNLOAD_URL|PUBLIC_URL|GOOSE_ART|STICKERS)__",
                           lambda m: configured[m.group(1)], template).encode("utf-8")

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args: Any) -> None:
            if os.environ.get("HONK_QUIET") != "1":
                # Never log room codes, query strings or request payloads.
                super().log_message("%s %s", getattr(self, "command", "?"), getattr(self, "path", "").split("?", 1)[0])

        def _serve(self, mime: str, raw: bytes, *, page: bool = False) -> None:
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("X-Content-Type-Options", "nosniff")
            # Ask intermediaries to leave the document intact. Injected analytics
            # would otherwise conflict with the site's same-origin script policy.
            self.send_header("Cache-Control", "no-store, no-transform" if page else "public, max-age=300, must-revalidate")
            if page:
                self.send_header("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
                self.send_header("Content-Security-Policy",
                                 "default-src 'self'; script-src 'self'; style-src 'self'; "
                                 "img-src 'self' data: blob:; object-src 'none'; base-uri 'none'; form-action 'self'")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(raw)

        def _send_json(self, status: int, body: dict[str, Any]) -> None:
            raw = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(int(status))
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(raw)

        def _read_json(self) -> dict[str, Any] | None:
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 65536:
                    return None
                data = json.loads(self.rfile.read(length).decode("utf-8"))
                # Reject lone surrogates before inserting text into SQLite.
                json.dumps(data, ensure_ascii=False).encode("utf-8")
                return data
            except Exception:
                return None

        def do_OPTIONS(self) -> None:
            self.send_response(HTTPStatus.NO_CONTENT)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.end_headers()

        def do_HEAD(self) -> None:
            self.do_GET()

        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            if parsed.path in ("/", "/index.html"):
                self._serve("text/html; charset=utf-8", rendered_html, page=True)
                return
            if parsed.path in paths:
                self._serve(*paths[parsed.path])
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
                try:
                    status, data = db.heartbeat(payload)
                except (TypeError, ValueError, OverflowError):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "请检查积分和时长格式"})
                    return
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
