#!/bin/bash
# Native QR round trips plus two Mac players on two throwaway loopback servers.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh --test
mkdir -p .build/share-check
install -m 644 server/web/goose.png .build/share-check/goose.png
swift scripts/prepare-mascot.swift .build/share-check
swiftc -parse-as-library -I .build/debug/Modules .build/debug/HonkSpineCore.build/*.swift.o \
    Sources/HonkSpineApp/AppCoordinator.swift Sources/HonkSpineApp/*/*.swift \
    scripts/verify-macos-share.swift -o .build/share-check/verify-macos-share
HONK_QUIET=1 HONK_TZ_OFFSET_HOURS=-7 python3 - <<'PY'
from http.server import ThreadingHTTPServer
from server import app
from threading import Thread
import subprocess

class TestDB(app.HonkDB):
    # Force one stale request. The player should refresh the server clock
    # and retry the score only, without creating a second room.
    rejected_once = False
    def heartbeat(self, payload, now=None):
        assert payload.get("day_key") == app.current_day_key()
        if not self.rejected_once:
            self.rejected_once = True
            payload = {**payload, "day_key": "1970-01-01"}
            status, response = super().heartbeat(payload, now)
            assert status == 409 and response["tz_offset_hours"] == -7
            return status, response
        return super().heartbeat(payload, now)

servers = []
try:
    for i in range(2):
        db = TestDB(":memory:")
        http = ThreadingHTTPServer(("127.0.0.1", 0), app.make_handler(db))
        servers.append((http, db))
        Thread(target=http.serve_forever, daemon=True).start()
    subprocess.run([".build/share-check/verify-macos-share", *(str(http.server_port) for http, _ in servers)],
                   check=True, timeout=60)
    # A change of server must rotate both player ID and authorisation secret.
    rows = [db.conn.execute("SELECT user_uuid,token_hash FROM players").fetchall() for _, db in servers]
    assert len(rows[0]) == 2 and len(rows[1]) == 1
    assert all(x["user_uuid"] != rows[1][0]["user_uuid"] and x["token_hash"] != rows[1][0]["token_hash"]
               for x in rows[0])
    assert all(db.rejected_once for _, db in servers)
    assert servers[0][1].conn.execute("SELECT COUNT(*) FROM rooms").fetchone()[0] == 1
    print("✓ independent credentials, player IDs, custom time zones and day rollover retries")
    server, db = servers[0]
    room = db.conn.execute("SELECT room_code FROM rooms").fetchone()[0]
    subprocess.run(["node", "scripts/verify-cross-platform.mjs", str(server.server_port), room],
                   check=True, timeout=30)
    assert db.leaderboard(scope="room", room_code=room)[1]["player_count"] == 2
    target = db.conn.execute("SELECT nickname FROM players JOIN pokes ON players.user_uuid=pokes.to_uuid").fetchone()
    assert target[0] == "host"
finally:
    for http, db in servers:
        http.shutdown()
        http.server_close()
        db.close()
PY
