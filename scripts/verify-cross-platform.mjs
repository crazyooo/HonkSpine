// Invoked by verify-macos-share.sh against its private, in-memory server only.
import assert from 'node:assert/strict';
import { OnlineClient } from '../windows/src/main/onlineClient.js';
import { StatsStore } from '../windows/src/core/statsStore.js';
import { roomCard, shareText } from '../server/web/share.js';

const [port, code] = process.argv.slice(2);
assert.match(port, /^\d{1,5}$/);
assert.match(code, /^GOOSE-[A-Z0-9]{4}$/);
const server = 'http://127.0.0.1:' + port;
const invite = shareText(roomCard(code, server));
const stats = new StatsStore();
const accounts = {};
const profile = { nickname:'windows', server, online:false, share:false };
const clock = new Date();
for (let i = 0; i < 50; i++) stats.record(6, clock);
const client = new OnlineClient({
  accounts, save() {}, getSettings: () => profile, getStats: () => stats.onlineDay(new Date()),
  applyServerClock: (key, offset) => stats.correctServerClock(key, offset),
  onPokes() { assert.fail('New player should have no previous pokes'); },
});
assert.equal(await client.room('join', invite, profile), code);
profile.online = true;
const heartbeat = await client.heartbeat();
assert.equal(heartbeat.tz_offset_hours, -7);
assert.equal(heartbeat.accepted_today_xp, 50);
const board = await client.board('room');
assert.equal(board.player_count, 3);
assert.equal(board.finishers, 3);
assert.equal(board.entries.find(p => p.nickname === 'windows').xp, 50);
assert.equal((await client.board('daily')).player_count, 0);
const mac = board.entries.find(p => p.nickname === 'host');
assert.equal(mac.xp, 122);
assert.equal(mac.best_streak, 320);
await client.poke(mac.user_uuid);
await assert.rejects(client.poke(mac.user_uuid), /刚嘎过/);
await client.room('leave');
assert.equal(accounts[server].room_code, '');
console.log('✓ Mac room → web invitation → Windows join, private standings, poke, cooldown and exit');
