import datetime as dt
import json
import io
import zipfile
import os
import secrets
import uuid
import tempfile
import threading
import unittest
from html import escape
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

os.environ["HONK_QUIET"] = "1"

import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import app as srv  # noqa: E402


class HonkServerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db = srv.HonkDB(Path(self.tmp.name) / "test.db")
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), srv.make_handler(self.db))
        self.port = self.server.server_port
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.db.close()
        self.tmp.cleanup()

    def request_json(self, method: str, path: str, body: dict | None = None):
        url = f"http://127.0.0.1:{self.port}{path}"
        data = json.dumps(body).encode("utf-8") if body is not None else None
        req = Request(url, data=data, method=method, headers={"Content-Type": "application/json"})
        try:
            with urlopen(req, timeout=5) as resp:
                return resp.status, json.loads(resp.read().decode("utf-8"))
        except HTTPError as e:
            return e.code, json.loads(e.read().decode("utf-8"))

    def test_heartbeat_auth_anticheat_room_and_poke_flow(self):
        alice = {"user_uuid": "11111111-1111-1111-1111-111111111111", "auth_token": secrets.token_urlsafe(32), "share_global": True}
        bob = {"user_uuid": "22222222-2222-2222-2222-222222222222", "auth_token": secrets.token_urlsafe(32), "share_global": True}

        # 1. Alice creates a room
        code, room = self.request_json("POST", "/api/v1/rooms", {**alice, "nickname": "大疯狂", "room_name": "护颈小队"})
        self.assertEqual(code, 200)
        room_code = room["room_code"]
        self.assertTrue(room_code.startswith("GOOSE-"))

        # 2. Bob joins the room
        code, joined = self.request_json("POST", "/api/v1/rooms/join", {**bob, "nickname": "工位搭子", "room_code": room_code})
        self.assertEqual(code, 200)
        self.assertEqual(joined["room_name"], "护颈小队")

        # 3. Both send heartbeats
        code, res_a = self.request_json("POST", "/api/v1/heartbeat", {
            **alice, "nickname": "大疯狂", "level": 4, "total_xp": 800, "today_xp": 180,
            "streak_seconds": 900, "longest_streak": 900, "perfect_parries": 2, "status": "good", "room_code": room_code,
        })
        self.assertEqual(code, 200)
        self.assertEqual(res_a["accepted_today_xp"], 180)

        code, res_b = self.request_json("POST", "/api/v1/heartbeat", {
            **bob, "nickname": "工位搭子", "level": 2, "total_xp": 320, "today_xp": 95,
            "streak_seconds": 300, "longest_streak": 300, "status": "critical", "room_code": room_code,
        })
        self.assertEqual(code, 200)

        # 4. Spoofed token rejected
        code, _ = self.request_json("POST", "/api/v1/heartbeat", {
            "user_uuid": alice["user_uuid"], "auth_token": secrets.token_urlsafe(32), "nickname": "黑客", "today_xp": 9999,
        })
        self.assertEqual(code, 401)

        # 5. Anti-cheat clamps huge 1-second XP spike
        code, clamped = self.request_json("POST", "/api/v1/heartbeat", {
            **alice, "nickname": "大疯狂", "today_xp": 40000, "room_code": room_code,
        })
        self.assertEqual(code, 200)
        self.assertLess(clamped["accepted_today_xp"], 500)

        # 6. Room leaderboard & global week leaderboard
        code, board = self.request_json("GET", f"/api/v1/leaderboard?scope=room&period=today&room_code={room_code}")
        self.assertEqual(code, 200)
        self.assertEqual(len(board["entries"]), 2)
        self.assertEqual(board["entries"][0]["nickname"], "大疯狂")
        self.assertEqual(board["entries"][1]["status"], "critical")

        code, week_board = self.request_json("GET", "/api/v1/leaderboard?scope=global&period=week")
        self.assertEqual(code, 200)
        self.assertEqual(len(week_board["entries"]), 2)

        # 7. Alice pokes Bob -> Bob receives poke on next heartbeat; second poke within 10m rate-limited
        code, poked = self.request_json("POST", "/api/v1/poke", {**alice, "target_uuid": bob["user_uuid"]})
        self.assertEqual(code, 200)
        code, rate_limited = self.request_json("POST", "/api/v1/poke", {**alice, "target_uuid": bob["user_uuid"]})
        self.assertEqual(code, 429)

        code, bob_hb = self.request_json("POST", "/api/v1/heartbeat", {**bob, "nickname": "工位搭子", "today_xp": 100, "room_code": room_code})
        self.assertEqual(code, 200)
        self.assertEqual(len(bob_hb["pokes"]), 1)
        self.assertIn("大疯狂", bob_hb["pokes"][0]["message"])

    def test_static_site_and_untrusted_routes(self):
        base = f"http://127.0.0.1:{self.port}"
        with urlopen(base + "/", timeout=5) as res:
            html = res.read().decode()
            self.assertIn('property="og:image"', html)
            self.assertIn('property="og:title" content="' + escape(srv.SITE_TITLE) + '"', html)
            self.assertIn('name="twitter:title" content="' + escape(srv.SITE_TITLE) + '"', html)
            self.assertIn("no-transform", res.headers["Cache-Control"])
            self.assertIn('id="leaderboard"', html)
            self.assertIn('href="#preview"', html)
            self.assertIn('href="#preview=corner"', html)
            self.assertIn('你一驼背', html)
            self.assertIn("camera=()", res.headers['Permissions-Policy'])
            self.assertIn("script-src 'self'", res.headers['Content-Security-Policy'])
            self.assertEqual(res.headers['Referrer-Policy'], "no-referrer")
            self.assertNotIn('__GOOSE_ART__', html)
            self.assertNotIn('__STICKERS__', html)
        with urlopen(base + "/styles.css") as css:
            styles = css.read().decode()
            self.assertIn('background-color: var(--paper)', styles)
            self.assertIn('--paper: #fffaf0;', styles)
            self.assertIn('color: var(--ink)', styles)
        for path, kind in srv.ASSETS.items():
            with self.subTest(path=path), urlopen(Request(base + "/" + path, method="HEAD")) as file:
                self.assertEqual(file.headers["Content-Type"], kind)
                self.assertGreater(int(file.headers["Content-Length"]), 100)
                self.assertEqual(file.read(), b"")
        for path in ("/../app.py", "/app.py", "/data/honkspine.db", "/web/index.html"):
            self.assertEqual(self.request_json("GET", path)[0], 404)

    def test_preview_assets_and_versioned_paths(self):
        base = f"http://127.0.0.1:{self.port}"
        with urlopen(base + "/console.png") as image:
            self.assertEqual(image.headers["Content-Type"], "image/png")
            data = image.read()
            self.assertTrue(data.startswith(b"\x89PNG\r\n\x1a\n"))
            self.assertEqual(int.from_bytes(data[16:20], "big"), 960)
        with urlopen(base + "/main.js?v=1") as script:
            self.assertIn("desktopPreview", script.read().decode())

    def test_sticker_download_matches_public_thumbnails(self):
        base = f"http://127.0.0.1:{self.port}"
        with urlopen(base + "/HonkSpine-stickers.zip", timeout=5) as response:
            self.assertEqual(response.headers["Content-Type"], "application/zip")
            pack = zipfile.ZipFile(io.BytesIO(response.read()))
        with pack:
            self.assertEqual(len(pack.namelist()), 6)
            self.assertIsNone(pack.testzip())
            for name in srv.STICKERS:
                with urlopen(base + "/stickers/" + name + ".png", timeout=5) as res:
                    png = res.read()
                self.assertEqual(png, pack.read("HonkSpine-" + name + ".png"))
                self.assertEqual(png[16:24], b'\x00\x00\x02\x00' * 2)

    def test_private_room_and_public_opt_in(self):
        player = {"user_uuid": str(uuid.uuid4()), "auth_token": secrets.token_urlsafe(32)}
        _, room = self.db.create_room({**player, "nickname": "室友"})
        code = room["room_code"]
        _, stats = self.db.heartbeat({**player, "room_code": code, "longest_streak": 300})
        self.assertEqual(stats["tz_offset_hours"], srv.TZ_OFFSET_HOURS)
        self.assertEqual(self.db.leaderboard()[1]["player_count"], 0)
        board = self.db.leaderboard(scope="room", room_code=code)[1]
        self.assertEqual((board["player_count"], board["finishers"]), (1, 1))
        self.assertNotIn("auth_token", str(board))
        self.assertNotIn("token_hash", str(board))
        self.db.heartbeat({**player, "share_global": True, "room_code": code})
        self.assertEqual(self.db.leaderboard()[1]["player_count"], 1)
        self.db.join_room({**player, "room_code": code, "share_global": False})
        self.assertEqual(self.db.leaderboard()[1]["player_count"], 0)
        self.db.heartbeat({**player, "share_global": "false", "room_code": code})
        self.assertEqual(self.db.leaderboard()[1]["player_count"], 0)

    def test_count_untruncated_and_current_period_only(self):
        now = dt.datetime(2026, 12, 15, 13, 0, tzinfo=srv.APP_TZ)
        for i in range(4):
            self.db.heartbeat({"user_uuid": str(uuid.uuid4()), "auth_token": secrets.token_urlsafe(32),
                               "share_global": True, "status": "offline" if i == 0 else "good",
                               "today_xp": i, "longest_streak": 299 + i},
                              now if i < 3 else now - dt.timedelta(days=1))
        board = self.db.leaderboard(limit=1, now=now)[1]
        self.assertEqual(len(board["entries"]), 1)
        self.assertEqual(board["entries"][0]["xp"], 2)
        self.assertEqual(board["player_count"], 3)
        self.assertEqual(board["online_count"], 2)
        self.assertEqual(board["finishers"], 2)
        self.assertEqual(self.db.leaderboard(period="week", now=now)[1]["player_count"], 4)
        self.assertEqual(self.db.leaderboard(now=now + dt.timedelta(minutes=4))[1]["online_count"], 0)
        self.assertEqual(self.db.leaderboard(now=now + dt.timedelta(days=1))[1]["player_count"], 0)

    def test_old_ledger_and_stale_midnight_heartbeat(self):
        before = dt.datetime(2026, 12, 13, 23, 59, 59, tzinfo=srv.APP_TZ)
        after = before + dt.timedelta(seconds=2)
        p = {"user_uuid": str(uuid.uuid4()), "auth_token": secrets.token_urlsafe(32),
             "today_xp": 600, "share_global": True, "day_key": srv.current_day_key(before)}
        self.db.heartbeat(p, before)
        status, reply = self.db.heartbeat(p, after)
        self.assertEqual(status, 409)
        self.assertEqual(reply["day_key"], srv.current_day_key(after))
        self.assertEqual(reply["tz_offset_hours"], srv.TZ_OFFSET_HOURS)
        status, _ = self.db.heartbeat({**p, "day_key": srv.current_day_key(after),
                                      "tz_offset_hours": srv.TZ_OFFSET_HOURS - 1}, after)
        self.assertEqual(status, 409)
        self.assertEqual(self.db.leaderboard(now=after)[1]["entries"], [])
        # Old clients omit day_key and still work.
        p.pop("day_key")
        self.assertEqual(self.db.heartbeat({**p, "today_xp": 4}, after)[1]["accepted_today_xp"], 4)
        self.assertEqual(self.db.leaderboard(period="week", now=after)[1]["entries"][0]["xp"], 4)
        self.assertEqual(self.db.leaderboard(now=before)[1]["entries"][0]["xp"], 600)

    def test_refreshes_do_not_issue_free_score_credit(self):
        at = dt.datetime(2026, 12, 15, 12, tzinfo=srv.APP_TZ)
        p = {"user_uuid": str(uuid.uuid4()), "auth_token": secrets.token_urlsafe(32)}
        self.db.heartbeat(p, at)
        for _ in range(15):
            _, result = self.db.heartbeat({**p,"today_xp": 45000}, at)
        self.assertEqual(result["accepted_today_xp"], 120)
        self.db.close()
        self.db = srv.HonkDB(Path(self.tmp.name) / "test.db")
        self.assertEqual(self.db.heartbeat({**p,"today_xp": 45000}, at)[1]["accepted_today_xp"], 120)
        later = at + dt.timedelta(minutes=30)
        self.assertEqual(self.db.heartbeat({**p,"today_xp": 520}, later)[1]["accepted_today_xp"], 520)
        self.assertEqual(self.db.heartbeat({**p,"today_xp": 510}, later)[1]["accepted_today_xp"], 510)

    def test_bad_inputs_never_create_a_public_player(self):
        player = {"user_uuid": str(uuid.uuid4()), "auth_token": secrets.token_urlsafe(32)}
        for value in ("invalid", None, {}):
            status, _ = self.request_json("POST", "/api/v1/heartbeat", {**player, "today_xp": value})
            self.assertEqual(status, 400)
        status, _ = self.request_json("POST", "/api/v1/rooms/join", {**player,"room_code":"GOOSE-BAD1"})
        self.assertEqual(status, 404)
        self.assertEqual(self.db.poke({**player, "target_uuid": str(uuid.uuid4())})[0], 401)
        self.assertEqual(self.db.leave_room(player)[0], 401)
        self.assertFalse(self.db.conn.in_transaction)
        self.assertEqual(self.db.conn.execute("SELECT count(*) FROM players").fetchone()[0], 0)


if __name__ == "__main__":
    unittest.main()
