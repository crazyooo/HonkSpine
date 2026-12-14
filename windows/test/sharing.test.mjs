import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  codeForServer, dailyBadge, defaultServer, incomingInvitation, parseInvitation,
  reportPacket, roomPacket, serverOrigin,
} from '../src/core/sharing.js';
import { StatsStore } from '../src/core/statsStore.js';
import { OnlineClient } from '../src/main/onlineClient.js';

const origin = defaultServer;
const code = 'GOOSE-AB34';
const deep = 'honkspine://join/' + code + '?server=' + encodeURIComponent(origin);
const web = origin + '/#room=' + code;
const localDate = new Date(2026, 11, 13, 23, 59);

test('今日最长连击的四个门槛取整，满级后不再催着加时', () => {
  for (const [seconds, title, target] of [
    [-1, '工位小鹅', 60], [59.99, '工位小鹅', 60], [60, '挺直新星', 300],
    [299.99, '挺直新星', 300], [300, '墨镜巡逻员', 900],
    [900, '金冠队长', 1800], [1800, '发光大鹅', 1800],
  ]) {
    const badge = dailyBadge(seconds);
    assert.equal(badge.title, title);
    assert.equal(badge.target, target);
  }
  assert.equal(dailyBadge(3600).next, null);
});

test('本地跨日只延续桌宠连击，战报按当天最长秒数结算', () => {
  const stats = new StatsStore();
  for (let i = 0; i < 60; i++) stats.record(1, localDate);
  const tomorrow = new Date(2026, 11, 14, 0, 0, 1);
  stats.record(1, tomorrow);
  assert.equal(stats.streak, 61);
  assert.equal(stats.day(tomorrow).longestStreak, 1);
  assert.equal(stats.day(localDate).longestStreak, 60);
  stats.breakStreak();
  stats.record(1, tomorrow);
  assert.equal(stats.day(tomorrow).longestStreak, 1);
});

test('服务器跨日不沿用历史余额；时区设置可跨重启且不影响本地战报', () => {
  const stats = new StatsStore();
  const first = new Date('2026-12-13T15:59:58Z');
  const last = new Date('2026-12-13T16:00:02Z');
  stats.syncServerDay('2026-12-13', 50, 8);
  stats.addXP(15, first);
  assert.equal(stats.onlineDayXP(first), 65);
  assert.equal(stats.onlineDayXP(last), 0);
  stats.addXP(20, last);
  assert.equal(stats.onlineDayXP(last), 20);
  const remote = new StatsStore();
  remote.syncServerDay('2026-12-13', 10, -5);
  const restored = new StatsStore(structuredClone(remote.data));
  assert.equal(restored.onlineDayXP(new Date('2026-12-14T04:59:00Z')), 10);
  assert.equal(restored.onlineDayXP(new Date('2026-12-14T05:00:00Z')), 0);
  assert.equal(restored.data.totalXP, 0);
});

test('战报使用本地日期和四项整数，文字标明单机，不暴露昵称、身份或房号', () => {
  const packet = reportPacket(origin + '/', localDate, {
    xp: 921, longestStreak: 333.8, perfectParries: 5, critiques: 2,
    nickname: 'MyPrivateName', room_code: code, user_uuid: 'PrivateID',
  }, 2);
  assert.equal(packet.url, origin + '/#report=20261213.921.333.5.2');
  assert.equal(new URL(packet.url).search, '');
  assert.match(packet.text, /墨镜巡逻员/);
  assert.match(packet.text, /单机第 2 名/);
  assert.ok(packet.text.endsWith(packet.url));
  assert.doesNotMatch(JSON.stringify(packet), /GOOSE-|MyPrivateName|PrivateID|room_code|user_uuid/);
  const bounds = reportPacket(origin, localDate, {
    xp: 1e8, longestStreak: 100000, perfectParries: NaN, critiques: -1,
  }, 1);
  assert.equal(bounds.url, origin + '/#report=20261213.999999.86400.0.0');
});

test('整段邀请、网页、Windows 启动链接和老自托管纯码都能解析', () => {
  const invite = roomPacket(origin, code.toLowerCase());
  assert.equal(invite.url, web);
  assert.equal(invite.code, code);
  for (const input of [
    ' goose-ab34 ', web, deep, invite.text, invite.text.replaceAll('\n', '\r\n'),
    '我在这里【' + code + '】，邀请链接：' + web + '。',
  ]) assert.equal(codeForServer(input, origin), code);
  assert.equal(codeForServer('team-2026', origin), 'TEAM-2026');
  assert.equal(codeForServer('http://localhost:8787/#room=' + code, 'http://localhost:8787'), code);
  assert.deepEqual(incomingInvitation(['HonkSpine.exe', '--', deep]), {
    code, server: origin, url: web,
  });
  assert.equal(incomingInvitation(['HonkSpine.exe', '--flag']), null);
});

test('拒绝不同服务器、畸形或冲突链接，不能用附带的正确口令掩盖错误', () => {
  const other = 'https://other.example/#room=' + code;
  assert.throws(() => codeForServer(other, origin), /与当前服务器不同/);
  for (const value of [
    '', 'A', code + ' ' + other, 'GOOSE-5678 ' + web, web + ' ' + web,
    'https://person@goose.crazymaxcode.com/#room=' + code,
    'http://goose.crazymaxcode.com/#room=' + code,
    web + '&extra=1', deep + '&server=' + origin,
    origin + '/#report=20261213.2.3.4.5',
    'https://other.example/path/#room=' + code,
    'honkspine://join/' + code + '?server=%ZZ',
    'honkspine://join/' + code,
    'GOOSE-AB34\nhttps://other.example/#room=GOOSE-BAD!', 'A'.repeat(2049),
  ]) assert.throws(() => codeForServer(value, origin), value);
  for (const input of [origin + '/..', origin + '/?', origin + '/#', origin + '/@host'])
    assert.throws(() => serverOrigin(input));
  assert.ok(incomingInvitation([deep, deep]).error);
  assert.ok(incomingInvitation(['honkspine://invalid/' + code]).error);
  assert.ok(incomingInvitation(['honkspine://join/' + code]).error);
  assert.equal(parseInvitation(web).server, origin);
});

function onlineSession() {
  const calls = [];
  const settings = { online: true, nickname: '朋友', server: origin, share: false };
  const accounts = {};
  const client = new OnlineClient({
    accounts, save: () => {}, getSettings: () => settings,
    applyServerClock: (key, offset) => key === '2026-12-14' && offset === 8,
    getStats: () => ({ today_xp: 10 }), onPokes: () => {},
    fetcher: async (url, init) => {
      if (url.searchParams.get('limit') === '1') return Response.json({ day_key: '2026-12-14' });
      calls.push({ route: url.pathname, body: init.body && JSON.parse(init.body), url });
      return Response.json({ room_code: code });
    },
  });
  return { client, settings, calls, accounts };
}

test('建房、加入与心跳都遵守分享范围，未确认与异服邀请不联网', async () => {
  const { client, settings, calls } = onlineSession();
  settings.online = false;
  await assert.rejects(client.room('join', web));
  settings.online = true;
  await assert.rejects(client.room('join', 'https://others.example/#room=' + code));
  assert.equal(calls.length, 0);
  await client.room('create');
  await client.room('join', roomPacket(origin, code).text);
  await client.heartbeat();
  assert.ok(calls.every((row) => row.body.share_global === false));
  assert.equal(calls[1].body.room_code, code);
  settings.share = true;
  await client.room('join', deep);
  assert.equal(calls.at(-1).body.share_global, true);
  await client.board('room');
  assert.equal(calls.at(-1).url.searchParams.has('user_uuid'), false);
});

test('切换服务器后，旧心跳结果不会覆盖当前时区、口令和消息', async () => {
  const { client, settings, accounts } = onlineSession();
  let applied = 0;
  client.onHeartbeat = () => applied++;
  client.fetcher = async () => {
    settings.server = 'https://other.example';
    return Response.json({ room_code: code, day_key: '2026-12-14' });
  };
  await assert.rejects(client.heartbeat(), /联机设置已变更/);
  assert.equal(applied, 0);
  assert.equal(accounts[origin].room_code, '');
});

test('用户确认后可直接加入，异服和失败都不触发后台心跳', async () => {
  const { client, settings, calls, accounts } = onlineSession();
  settings.online = false;
  const profile = { server: origin, nickname: '小鹅', share: false };
  await assert.rejects(client.room('join', web, { ...profile, server: 'https://other.example' }));
  await assert.rejects(client.room('join', 'https://other.example/#room=' + code, profile));
  assert.equal(calls.length, 0);
  const previous = client.fetcher;
  client.fetcher = async () => Response.json({ error: '未找到好友房' }, { status: 404 });
  await assert.rejects(client.room('join', web, profile), /未找到/);
  assert.equal(settings.online, false);
  assert.equal(accounts[origin].room_code, '');
  await assert.rejects(client.heartbeat());
  client.fetcher = previous;
  assert.equal(await client.room('join', web, profile), code);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].route, '/api/v1/rooms/join');
  assert.equal(calls[0].body.nickname, '小鹅');
  assert.equal(calls[0].body.share_global, false);
});

test('首次建房只向当前服务器发一次带有本次公开选择的请求', async () => {
  const { client, settings, calls } = onlineSession();
  settings.online = false;
  const explicit = { server: origin, nickname: '工位搭子', share: true };
  assert.equal(await client.room('create', '', explicit), code);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].route, '/api/v1/rooms');
  assert.equal(calls[0].body.share_global, true);
  assert.equal(calls[0].body.nickname, '工位搭子');
});

test('五分钟达标按服务器午夜分开，自托管切换时重算成绩和招架', () => {
  const stats = new StatsStore({ serverDays: { '2026-12-13': 20 } });
  const before = new Date('2026-12-13T15:59:59Z');
  const after = new Date('2026-12-13T16:00:01Z');
  for (let i = 0; i < 50; i++) stats.record(6, before);
  stats.event('perfectParry', before);
  stats.record(1, after);
  stats.event('crit', after);
  assert.deepEqual(stats.onlineDay(before), {
    day_key: '2026-12-13', today_xp: 70, longest_streak: 300, critiques: 0, perfect_parries: 1,
  });
  assert.deepEqual(stats.onlineDay(after), {
    day_key: '2026-12-14', today_xp: 0, longest_streak: 1, critiques: 1, perfect_parries: 0,
  });
  assert.equal(stats.streak, 301);
  const reloaded = new StatsStore(structuredClone(stats.data));
  assert.ok(reloaded.correctServerClock('2026-12-13', -5, after));
  assert.deepEqual(reloaded.onlineDay(after), {
    day_key: '2026-12-13', today_xp: 50, longest_streak: 301, critiques: 1, perfect_parries: 1,
  });
  reloaded.resetServerClock();
  assert.deepEqual(reloaded.onlineDay(after), stats.onlineDay(after));
  assert.equal(reloaded.data.totalXP, 50);
  for (let i = 0; i < 72; i++) reloaded.record(1, new Date(after.getTime() + i * 3600000));
  assert.equal(Object.keys(reloaded.data.serverWindows).length, 48);
});

test('日期冲突只校时重试一次，重新计算日榜且丢弃失败回包中的分数和消息', async () => {
  const stats = new StatsStore();
  const now = new Date('2026-12-14T00:03:00Z');
  const prior = new Date('2026-12-13T14:00:00Z');
  for (let i = 0; i < 50; i++) stats.record(6, prior);
  stats.breakStreak();
  stats.record(6, now);
  const { client } = onlineSession();
  const sent = [];
  const received = [];
  client.getStats = () => stats.onlineDay(now);
  client.applyServerClock = (key, offset) => stats.correctServerClock(key, offset, now);
  client.onHeartbeat = (value) => received.push(value);
  client.onPokes = () => assert.fail('失败时不应处理消息');
  client.fetcher = async (_url, init) => {
    if (!init.body) return Response.json({ day_key:'2026-12-14', tz_offset_hours:8 });
    sent.push(JSON.parse(init.body));
    if (sent.length === 1)
      return Response.json({
        error: '结算日期已变化', day_key: '2026-12-13', tz_offset_hours: -5,
        accepted_today_xp: 99999, pokes: [{ message: '不要显示' }],
      }, { status: 409 });
    return Response.json({ ok: true, day_key: '2026-12-13', accepted_today_xp: 51 });
  };
  await client.heartbeat();
  assert.equal(sent.length, 2);
  assert.deepEqual(sent.map((s) => [s.day_key, s.today_xp, s.longest_streak]), [
    ['2026-12-14', 1, 6],
    ['2026-12-13', 51, 300],
  ]);
  assert.equal(received.length, 1);
  assert.equal(stats.data.totalXP, 51);
  assert.equal(stats.onlineDay(now).today_xp, 51);
});

test('同一时区跨零点重试时，不能把昨晚的五分钟挑战计入今天', async () => {
  const stats = new StatsStore();
  let now = new Date('2026-12-13T15:59:59Z');
  for (let i = 0; i < 50; i++) stats.record(6, now);
  const { client } = onlineSession();
  const sent = [];
  client.getStats = () => stats.onlineDay(now);
  client.applyServerClock = (key, offset) => stats.correctServerClock(key, offset, now);
  client.fetcher = async (_url, init) => {
    if (!init.body) return Response.json({ day_key:'2026-12-13', tz_offset_hours:8 });
    sent.push(JSON.parse(init.body));
    now = new Date('2026-12-13T16:00:01Z');
    return Response.json({
      error: '冲突', day_key: '2026-12-14', tz_offset_hours: 8,
    }, { status: 409 });
  };
  await assert.rejects(client.heartbeat(), /冲突/);
  assert.deepEqual(sent.map((s) => [s.day_key, s.today_xp, s.longest_streak]), [
    ['2026-12-13', 50, 300],
    ['2026-12-14', 0, 0],
  ]);
});

test('非日期错误、无效时区、旧服务返回的冲突不改时钟也不重试', async () => {
  const now = new Date('2026-12-14T00:03:00Z');
  for (const [status, key, offset, switchOrigin = false] of [
    [409, '2026-12-14', 8],
    [429, '2026-12-13', -5],
    [409, '2026-12-13', 24],
    [409, '2026-12-13', '-5'],
    [409, '2025-12-13', -5],
    [409, '2026-12-13', -5, true],
  ]) {
    const stats = new StatsStore();
    const { client, settings } = onlineSession();
    let count = 0;
    client.getStats = () => stats.onlineDay(now);
    client.applyServerClock = (day, hours) => stats.correctServerClock(day, hours, now);
    client.fetcher = async (_url, init) => {
      if (!init.body) return Response.json({ day_key:'2026-12-14', tz_offset_hours:8 });
      count++;
      if (switchOrigin) settings.server = 'https://another.example';
      return Response.json({
        error: '冲突', day_key: key, tz_offset_hours: offset,
      }, { status });
    };
    await assert.rejects(client.heartbeat());
    assert.equal(count, 1);
    assert.equal(stats.data.serverOffsetHours, 8);
  }
});

test('两服日期相同也要先校时，不能把新服昨天的五分钟成绩发给今天', async () => {
  const clock = new Date('2026-12-14T10:00:00Z');
  const then = new Date('2026-12-14T02:00:00Z');
  const stats = new StatsStore();
  for (let i = 0; i < 50; i++) stats.record(6, then);
  stats.event('perfectParry', then);
  stats.breakStreak();
  stats.record(6, clock);
  const { client, settings } = onlineSession();
  client.getStats = () => stats.onlineDay(clock);
  client.applyServerClock = (day, offset) => stats.correctServerClock(day, offset, clock);
  const sent = [], before = [];
  client.fetcher = async (url, init) => {
    const tz = url.origin === origin ? 8 : -5;
    if (init.method === 'GET') {
      assert.equal(url.searchParams.get('limit'), '1');
      assert.equal(init.body, undefined);
      before.push(tz);
      return Response.json({ day_key:'2026-12-14', tz_offset_hours:tz });
    }
    const body = JSON.parse(init.body);
    sent.push([body.tz_offset_hours, body.day_key, body.today_xp, body.longest_streak, body.perfect_parries]);
    return Response.json({ ok:true, day_key:'2026-12-14', tz_offset_hours:tz });
  };
  await client.heartbeat();
  settings.server = 'https://friend.example';
  stats.resetServerClock();
  await client.heartbeat();
  await client.heartbeat();
  assert.deepEqual(before, [8, -5]);
  assert.deepEqual(sent, [
    [8, '2026-12-14', 51, 300, 1],
    [-5, '2026-12-14', 1, 6, 0],
    [-5, '2026-12-14', 1, 6, 0],
  ]);
});
