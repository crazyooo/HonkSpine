import datetime as dt
import json
import os
import tempfile
import threading
import unittest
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
        alice = {"user_uuid": "11111111-1111-1111-1111-111111111111", "auth_token": "alice-secret-token-123456"}
        bob = {"user_uuid": "22222222-2222-2222-2222-222222222222", "auth_token": "bob-secret-token-654321"}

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
            "user_uuid": alice["user_uuid"], "auth_token": "wrong-token-000000000000", "nickname": "黑客", "today_xp": 9999,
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

        # 8. Public HTML web page renders with locked dark background
        with urlopen(f"http://127.0.0.1:{self.port}/", timeout=5) as html_resp:
            self.assertEqual(html_resp.status, 200)
            html = html_resp.read().decode("utf-8")
            self.assertIn("HonkSpine", html)
            self.assertIn("background-color: #080c12;", html)
            self.assertNotIn("class=\"grid-bg\"", html)


if __name__ == "__main__":
    unittest.main()
