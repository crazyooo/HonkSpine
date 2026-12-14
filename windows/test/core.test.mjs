import test from 'node:test';
import assert from 'node:assert/strict';
import {
  baseline,
  median,
  calibrate,
  evaluate,
  selectView,
  ipdReliable,
} from '../src/core/calibration.js';
import { PostureStateMachine, StretchExercise } from '../src/core/stateMachine.js';
import { StatsStore, levelFor, dayKey } from '../src/core/statsStore.js';
import { localBoard, battleReport } from '../src/core/leaderboard.js';
import { ScenesStore } from '../src/core/scenesStore.js';
import {
  OnlineClient,
  defaultServer,
  serverOrigin,
  mapOnlineStatus,
} from '../src/main/onlineClient.js';
import { VoicePacks } from '../src/main/voicePacks.js';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const straight = {
  eyeY: 0.35,
  faceHeight: 0.28,
  ipd: 0.12,
  roll: 0,
  yaw: 0,
  neckGap: 0.6,
  shoulderTilt: 0,
};
const slouch = { ...straight, eyeY: 0.45 };
const view = calibrate(straight, slouch);
const frame = (changes) => ({ ...straight, ...changes });
const good = { bad: false },
  bad = { bad: true };
const at = (h = 10, m = 0, d = 3) => new Date(2026, 11, d, h, m);
const copy = (x) => JSON.parse(JSON.stringify(x));
function tick(machine, first, last, condition) {
  const events = [];
  for (let i = first; i <= last; i++) {
    const result = machine.step(i, condition);
    if (result.event) events.push([i, result.event]);
  }
  return events;
}

test('中位数抵抗离群点，缺失骨架不污染标定', () => {
  assert.equal(median([0.4, 0.12, NaN, 0.22, 0.3]), 0.26);
  const ref = baseline([
    null,
    frame({ eyeY: 0.8, neckGap: null }),
    straight,
    straight,
  ]);
  assert.deepEqual(ref, straight);
  assert.throws(() => baseline([straight, null]));
});
test('两步标定拒绝相反或过近的样本，使用两姿势中点判定塌腰', () => {
  assert.throws(() => calibrate(slouch, straight));
  assert.throws(() => calibrate(straight, frame({ eyeY: 0.351 })));
  assert.equal(evaluate(view, straight).bad, false);
  assert.deepEqual(evaluate(view, slouch).reasons, ['塌腰']);
});
test('侧头时双眼投影变化不影响距离判定，向前靠仍会预警', () => {
  const side = frame({ yaw: 36, ipd: 0.2 });
  assert.equal(evaluate(view, side, Array(5).fill(0.2)).bad, false);
  assert.deepEqual(evaluate(view, { ...side, faceHeight: 0.35 }).reasons, [
    '乌龟颈',
  ]);
});
test('仅最近五帧决定 IPD 是否可信，眼镜反光退回脸高', () => {
  assert.ok(!ipdReliable([0.12, 0.12, 0.12, 0.12]));
  assert.ok(ipdReliable([4, 0.12, 0.12, 0.12, 0.12, 0.12]));
  const glare = [0.12, 0.24, 0.12, 0.12, 0.12];
  assert.ok(!ipdReliable(glare));
  const result = evaluate(view, straight, glare);
  assert.ok(result.reflective);
  assert.equal(result.bad, false);
  assert.ok(evaluate(view, frame({ faceHeight: 0.36 }), glare).bad);
});
test('歪头、缩脖、高低肩可独立触发，缺失骨架时脸部判断继续', () => {
  assert.deepEqual(evaluate(view, frame({ roll: -15 })).reasons, ['歪头']);
  assert.deepEqual(evaluate(view, frame({ neckGap: 0.4 })).reasons, ['缩脖']);
  assert.deepEqual(evaluate(view, frame({ shoulderTilt: -10 })).reasons, [
    '高低肩',
  ]);
  assert.deepEqual(
    evaluate(view, frame({ neckGap: null, shoulderTilt: null, roll: 18 }))
      .reasons,
    ['歪头']
  );
});
test('双基准按最近视角自动切换，切换后使用对应高度', () => {
  const side = calibrate(
    frame({ yaw: 40, eyeY: 0.5 }),
    frame({ yaw: 40, eyeY: 0.62 })
  );
  const f = frame({ yaw: 33, eyeY: 0.5 });
  assert.equal(selectView([view, side], f), side);
  assert.equal(selectView([view, side], straight), view);
  assert.equal(evaluate(side, f).bad, false);
});
test('持续不良姿势在 10 秒预警、25 秒暴击，重复提醒延长间隔', () => {
  const m = new PostureStateMachine();
  tick(m, 0, 9, bad);
  assert.equal(m.phase, 'grace');
  tick(m, 10, 24, bad);
  assert.equal(m.phase, 'warning');
  assert.deepEqual(tick(m, 25, 115, bad), [
    [25, 'crit'],
    [55, 'crit'],
    [115, 'crit'],
  ]);
});
test('连续纠正两秒才招架，摇摆重置计时，同一预警只奖励一次', () => {
  const m = new PostureStateMachine();
  tick(m, 0, 17, bad);
  tick(m, 18, 19, good);
  assert.equal(m.phase, 'warning');
  m.step(20, bad);
  assert.deepEqual(tick(m, 21, 26, good), [[23, 'perfectParry']]);
  assert.equal(m.phase, 'good');
  assert.deepEqual(tick(m, 27, 30, bad), []);
  assert.deepEqual(tick(m, 31, 35, good), []);
});
test('暴击后挺直可以恢复，不能再领取完美招架', () => {
  const m = new PostureStateMachine();
  tick(m, 0, 26, bad);
  assert.deepEqual(tick(m, 27, 30, good), []);
  assert.equal(m.phase, 'good');
});
test('15 秒离座与 10 分钟无输入触发休眠，休战和锁屏停止计分', () => {
  const m = new PostureStateMachine();
  tick(m, 0, 14, null);
  assert.equal(m.phase, 'away');
  m.step(15, null);
  assert.equal(m.phase, 'sleep');
  m.step(16, good, { idle: 599 });
  assert.equal(m.phase, 'good');
  for (const options of [{ idle: 600 }, { locked: true }, { paused: true }])
    assert.equal(m.step(17, good, options).goodSeconds, 0);
});
test('缺帧、倒拨时间、无基准和重复回调不能积攒 XP', () => {
  const m = new PostureStateMachine();
  m.step(0, good);
  assert.equal(m.step(1, good).goodSeconds, 1);
  for (const t of [50, 50, 40]) assert.equal(m.step(t, good).goodSeconds, 0);
  assert.equal(
    m.step(41, null, { present: true, calibrated: false }).goodSeconds,
    0
  );
  assert.equal(m.step(42, good).goodSeconds, 0);
});
test('每六秒一次 XP，余数跨进程保留，拒绝用离线时长补分', () => {
  const s = new StatsStore();
  s.record(5, at());
  s.breakStreak();
  const resumed = new StatsStore(copy(s.data));
  assert.equal(resumed.record(1, at()), 1);
  assert.equal(resumed.record(86400, at()), 0);
  assert.equal(resumed.day(at()).longestStreak, 5);
  assert.equal(resumed.day(at()).xp, 1);
});
test('永久等级按累计经验结算，余额拒绝负数、透支与重复花费', () => {
  const s = new StatsStore();
  s.addXP(105, at());
  assert.equal(levelFor(s.data.totalXP), 2);
  assert.ok(s.spendXP(100));
  assert.ok(!s.spendXP(10));
  assert.ok(!s.spendXP(-2));
  const resumed = new StatsStore(copy(s.data));
  assert.equal(resumed.balance, 5);
  assert.equal(levelFor(resumed.data.totalXP), 2);
});
test('扣费写盘失败后同一小时重试，本地战报、联机积分与新增长一致', () => {
  const s = new StatsStore();
  const now = at(10, 5);
  s.addXP(20, now);
  const initial = copy(s.data);
  assert.throws(() => s.buyQuietBreak(now, () => { throw Error('disk full'); }), /disk full/);
  assert.deepEqual(s.data, initial);
  assert.equal(s.onlineDayXP(now), 20);
  let saved;
  assert.ok(s.buyQuietBreak(now, (data) => { saved = copy(data); }));
  assert.equal(saved.bribeUntil, now.getTime() + 300000);
  assert.equal(new StatsStore(saved).onlineDayXP(now), 10);
  assert.equal(s.balance, 10);
  assert.equal(s.day(now).xp, 10);
  assert.equal(s.onlineDayXP(now), 10);
  s.record(6, at(10, 6));
  assert.equal(s.day(now).xp, 11);
  assert.equal(s.onlineDayXP(now), 11);
  assert.equal(s.onlineDay(now).longest_streak, 6);
});
test('舒展奖励写盘失败不占冷却，重新保存后同一小时只可领取一次', () => {
  const s = new StatsStore();
  const now = at(10, 8);
  const claim = (next) => next.claimStretchReward(now);
  let writes = 0;
  s.record(6, now);
  assert.throws(() => s.commit(claim, () => { throw Error('disk full'); }));
  assert.equal(s.balance, 1);
  assert.ok(s.commit(claim, () => writes++));
  assert.ok(!s.commit(claim, () => writes++));
  assert.equal(writes, 1);
  s.record(6, at(10, 9));
  assert.equal(s.balance, 102);
  assert.equal(s.onlineDayXP(now), 102);
  assert.equal(s.onlineDay(now).longest_streak, 12);
});
test('花费同步扣减今日战报和服务器日榜，不能扣成负数或改写昨天', () => {
  const s = new StatsStore();
  const morning = new Date(2026, 11, 12, 9, 0);
  const later = new Date(2026, 11, 12, 9, 30);
  const next = new Date(2026, 11, 13, 9, 30);
  s.addXP(105, morning);
  assert.ok(s.spendXP(10, later));
  assert.equal(s.day(later).xp, 95);
  assert.equal(s.onlineDayXP(later), 95);
  s.addXP(4, next);
  assert.ok(s.spendXP(10, next));
  assert.equal(s.day(next).xp, 0);
  assert.equal(s.onlineDayXP(next), 0);
  assert.equal(s.yesterdayAt(next), 95);
  assert.equal(s.balance, 89);
  assert.equal(s.data.totalXP, 109);
});
test('同一分钟先花费再得分，重启后昨日同期仍按净额结算', () => {
  const s = new StatsStore();
  s.addXP(105, new Date(2026, 11, 12, 9, 0));
  assert.ok(s.spendXP(10, new Date(2026, 11, 12, 9, 30)));
  s.record(6, new Date(2026, 11, 12, 9, 30, 6));
  const restored = new StatsStore(copy(s.data));
  assert.equal(restored.balance, 96);
  assert.equal(restored.yesterdayAt(new Date(2026, 11, 13, 9, 29)), 105);
  assert.equal(restored.yesterdayAt(new Date(2026, 11, 13, 9, 30)), 96);
});
test('跨服务器零点扣费，心跳和重启不会提前抹掉负数净额', () => {
  // Put server midnight around 11 am local time in every runner time zone.
  const midnight = new Date(2026, 11, 12, 11, 0);
  midnight.setUTCMinutes(0);
  const offset = (24 - midnight.getUTCHours()) % 24;
  const s = new StatsStore({ serverOffsetHours: offset });
  const before = new Date(+midnight - 600000);
  const after = new Date(+midnight + 60000);
  s.addXP(20, before);
  assert.equal(s.onlineDayXP(before), 20);
  assert.ok(s.spendXP(10, after));
  assert.equal(s.onlineDayXP(after), 0);
  s.syncServerDay(s.activeServerDayKey(after), 0, offset);
  const restored = new StatsStore(copy(s.data));
  const first = new Date(+after + 60000);
  const second = new Date(+after + 120000);
  restored.addXP(6, first);
  assert.equal(restored.onlineDayXP(first), 0);
  restored.addXP(5, second);
  assert.equal(restored.onlineDayXP(second), 1);
  assert.equal(restored.day(after).xp, 21);
  assert.equal(restored.onlineDayXP(before), 20);
});
test('颈椎操奖励跨重启执行完整 30 分钟冷却，回拨时间无效', () => {
  const s = new StatsStore();
  assert.ok(s.claimStretchReward(at()));
  const resumed = new StatsStore(copy(s.data));
  assert.ok(!resumed.claimStretchReward(at(9, 59)));
  assert.ok(!resumed.claimStretchReward(at(10, 29)));
  assert.ok(resumed.claimStretchReward(at(10, 30)));
  assert.equal(resumed.balance, 200);
});
test('昨日同时刻比较精确到分钟，旧整点槽只计已完成时段', () => {
  const s = new StatsStore();
  s.addXP(3, at(9, 32, 2));
  s.addXP(5, at(10, 21, 2));
  s.addXP(7, at(10, 22, 2));
  s.data.days[dayKey(at(10, 0, 2))].hourlyXP = { 8: 2, 11: 12 };
  assert.equal(s.yesterdayAt(at(10, 21)), 10);
  assert.equal(s.yesterdayAt(at(10, 22)), 17);
  assert.equal(s.yesterdayAt(at(0, 0, 1)), 0);
});
test('新建和修改工位在保存前不改变监测基准，放弃后仍使用原工位', () => {
  const s = new ScenesStore();
  const original = s.save({ name: 'Office', views: [view] });
  const edit = s.draft();
  edit.views[0].upright.eyeY = 0.9;
  assert.deepEqual(s.active.views[0], view);
  const draft = s.draft(true);
  assert.equal(draft.id, null);
  assert.deepEqual(draft.views, []);
  assert.equal(new ScenesStore(copy(s)).active.id, original.id);
  draft.views = [view];
  s.commit((next) => next.save({ ...draft, name: 'Home' }), () => {});
  assert.equal(s.scenes.length, 2);
  assert.notEqual(s.activeId, original.id);
});
test('工位保存或切换写盘失败保留原名称与选择', () => {
  const s = new ScenesStore();
  const a = s.save({ name: 'Office', views: [view] });
  const b = s.save({ name: 'Home', views: [view] });
  const fail = () => { throw Error('write failed'); };
  assert.throws(() => s.commit((next) => next.select(a.id), fail), /write failed/);
  assert.throws(() => s.commit((next) => next.save({ ...b, name: 'New' }), fail), /write failed/);
  assert.equal(s.activeId, b.id);
  assert.equal(s.active.name, 'Home');
});
test('工位凭 ID 编辑，新建同名和改名冲突均保留原场景', () => {
  const s = new ScenesStore();
  const a = s.save({ name: 'Office', views: [view] });
  assert.throws(() => s.save({ name: ' office ', views: [view] }));
  const b = s.save({ name: '家', views: [view] });
  assert.throws(() => s.save({ id: b.id, name: 'Office', views: [view] }));
  assert.equal(s.active.name, '家');
  s.save({ id: a.id, name: '工位 A', views: [view, view] });
  assert.equal(new ScenesStore(copy(s)).active.views.length, 2);
  assert.throws(() => s.select('missing'));
  s.select(null);
  assert.equal(s.active, undefined);
});
test('八位 NPC 加本人，排序与战报上的 XP、名次一致', () => {
  const board = localBoard('小白', 999, at());
  assert.equal(board.length, 9);
  assert.ok(board[0].self);
  assert.equal(new Set(board.map((r) => r.nickname)).size, 9);
  const s = new StatsStore();
  s.addXP(999, at());
  s.event('perfectParry', at());
  const report = battleReport({
    nickname: '小白',
    level: levelFor(999),
    day: s.day(at()),
    rank: 1,
  });
  assert.match(report, /999 XP/);
  assert.match(report, /第 1 名/);
  assert.match(report, /完美招架 1 次/);
});
function onlineStub() {
  const settings = {
      server: defaultServer,
      online: true,
      nickname: '小白',
      share: true,
    },
    accounts = {},
    calls = [],
    pokes = [];
  const client = new OnlineClient({
    accounts,
    save: () => {},
    getSettings: () => settings,
    applyServerClock: (day, zone) => day === '2026-12-03' && zone === 8,
    getStats: () => ({
      level: 2,
      total_xp: 150,
      day_key: '2026-12-03',
      today_xp: 30,
      streak_seconds: 12,
      longest_streak: 18,
      critiques: 1,
      perfect_parries: 2,
      status: 'good',
    }),
    onPokes: (rows) => pokes.push(...rows),
    fetcher: async (url, init) => {
      if (url.searchParams.get('limit') === '1') return Response.json({ day_key: '2026-12-03' });
      calls.push({
        url,
        body: init.body && JSON.parse(init.body),
        method: init.method,
      });
      return Response.json(
        url.pathname.endsWith('heartbeat')
          ? {
              day_key: '2026-12-03',
              accepted_today_xp: 30,
              pokes: [{ from_name: '朋友', message: '朋友 嘎了你一下！' }],
            }
          : { room_code: 'GOOSE-AB12' }
      );
    },
  });
  return { client, settings, accounts, calls, pokes };
}
test('心跳仅发送白名单统计字段，64 位令牌重用并按服务器隔离', async () => {
  const { client, settings, accounts, calls, pokes } = onlineStub();
  await client.heartbeat();
  await client.heartbeat();
  assert.equal(calls[0].url.pathname, '/api/v1/heartbeat');
  assert.deepEqual(
    Object.keys(calls[0].body).sort(),
    'auth_token critiques day_key level longest_streak nickname perfect_parries room_code share_global status streak_seconds today_xp total_xp tz_offset_hours user_uuid'
      .split(' ')
      .sort()
  );
  assert.match(calls[0].body.auth_token, /^[a-f0-9]{64}$/);
  assert.equal(calls[0].body.auth_token, calls[1].body.auth_token);
  assert.equal(pokes.length, 2);
  settings.server = 'https://example.test';
  await client.heartbeat();
  assert.notEqual(accounts[defaultServer].auth_token, calls[2].body.auth_token);
});
test('创建、加入、离开、日周榜与隔空嘎使用对应路由，禁用联机时停止请求', async () => {
  const { client, settings, calls } = onlineStub();
  await client.room('create');
  await client.room('join', ' goose-ab12 ');
  await client.board('room');
  await client.board('weekly');
  await client.poke('another-id');
  await client.room('leave');
  assert.deepEqual(
    calls.map((c) => c.url.pathname.replace('/api/v1/', '')),
    ['rooms', 'rooms/join', 'leaderboard', 'leaderboard', 'poke', 'rooms/leave']
  );
  assert.equal(calls[2].url.searchParams.get('room_code'), 'GOOSE-AB12');
  assert.equal(calls[2].url.searchParams.get('period'), 'today');
  assert.equal(calls[3].url.searchParams.get('period'), 'week');
  await assert.rejects(client.board('room'));
  settings.online = false;
  await assert.rejects(client.heartbeat());
  assert.equal(calls.length, 6);
});
test('线上状态映射、自定义房间口令、服务端报错透传与跨时区当日积分保护', async () => {
  assert.equal(mapOnlineStatus('good'), 'good');
  assert.equal(mapOnlineStatus('warning'), 'warning');
  assert.equal(mapOnlineStatus('grace'), 'warning');
  assert.equal(mapOnlineStatus('crit'), 'critical');
  assert.equal(mapOnlineStatus('paused'), 'truce');
  assert.equal(mapOnlineStatus('sleep'), 'sleeping');
  assert.equal(mapOnlineStatus('closed'), 'offline');
  assert.equal(mapOnlineStatus('away'), 'offline');

  const s = new StatsStore();
  // 模拟纽约 23:59 与次日 00:01（均属于服务端 2026-12-04）
  const beforeMid = new Date('2026-12-04T04:59:00Z');
  const afterMid = new Date('2026-12-04T05:01:00Z');
  s.syncServerDay('2026-12-04', 0);
  s.addXP(80, beforeMid);
  assert.equal(s.onlineDayXP(beforeMid), 80);
  assert.equal(s.onlineDayXP(afterMid), 80);

  const { client } = onlineStub();
  await client.room('join', 'team-2026');
  client.fetcher = async () =>
    Response.json({ error: 'poke cooldown: 420s' }, { status: 429 });
  await assert.rejects(client.poke('other-user'), /poke cooldown: 420s/);
});
test('颈椎操必须满 15 秒才发奖，且超过 6 秒缺帧重置状态机并通知打断连击', () => {
  const ex = new StretchExercise(0, 10);
  assert.equal(ex.update(-15, 11).status, 'active');
  assert.equal(ex.update(0, 12).status, 'active');
  assert.equal(ex.update(15, 13).status, 'active');
  // 第 4 秒完成 4 步，未满 15 秒不发奖
  assert.equal(ex.update(0, 14).status, 'active');
  assert.equal(ex.update(0, 24.9).status, 'active');
  // 满 15 秒只发奖一次
  assert.equal(ex.update(0, 25).status, 'complete');
  assert.equal(ex.update(0, 26).status, 'done');

  const m = new PostureStateMachine();
  m.step(0, good);
  assert.equal(m.step(1, good).reset, false);
  const gap = m.step(10, good);
  assert.equal(gap.reset, true);
  assert.equal(gap.goodSeconds, 0);
});
test('VoicePacks 子目录被删除时回退内置台词而不抛错', () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'honk-vp-'));
  try {
    const vp = new VoicePacks(tmp);
    fs.rmSync(path.join(tmp, 'crit'), { recursive: true, force: true });
    const picked = vp.pick('crit');
    assert.ok(picked && typeof picked.text === 'string' && picked.text.length > 0);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
test('首次身份保存失败时，重试不会发送未保存的令牌', async () => {
  const { client, accounts, calls } = onlineStub();
  client.save = () => { throw Error('storage unavailable'); };
  await assert.rejects(client.heartbeat(), /storage unavailable/);
  await assert.rejects(client.heartbeat(), /storage unavailable/);
  assert.deepEqual(accounts, {});
  assert.equal(calls.length, 0);
});
test('远端服务器限制为不含凭据的 HTTPS 源，本机测试支持 HTTP', () => {
  assert.equal(serverOrigin('http://localhost:8000/'), 'http://localhost:8000');
  for (const value of [
    'http://example.test',
    'https://user@example.test',
    'https://example.test/sub',
    'ftp://example.test',
  ])
    assert.throws(() => serverOrigin(value));
});
