import test from 'node:test';
import assert from 'node:assert/strict';
import { measure, TIMEOUT } from './web/game.js';
import { badgeFor, formatTime, reactionTitle } from './web/poster.js';
import { duelCard, readLink, inviteCode, nativeJoinURL, roomCard, shareText } from './web/share.js';
import { dailyBadge, roomPacket, reportPacket, codeForServer, incomingInvitation } from '../windows/src/core/sharing.js';

const site = 'https://goose.crazymaxcode.com';

test('Only three valid rounds count. A penalty counts in the rounded mean.', () => {
  assert.deepEqual(measure(null, 10), { ms: TIMEOUT, reason: '抢跑啦' });
  assert.deepEqual(measure(10, 2010), { ms: TIMEOUT, reason: '超时啦' });
  assert.equal(measure(10, Infinity).ms, TIMEOUT);
  assert.equal(measure(10, 10).ms, 1);
  assert.equal(measure(65, 200.6).ms, 136);
  const result = duelCard([202, 298, TIMEOUT], site);
  assert.equal(result.score, 833);
  assert.deepEqual(readLink('#duel=202.298.2000', site), result);
  assert.equal(shareText(result).split('\n').at(-1), result.url);
  assert.match(shareText(result), /833/);
  for (const times of [[], [1, 2], [1, 2, 3, 4], [1, 2, 0], [-1, 2, 30], [1, NaN, 2], [1, 2, 2001], [1.1, 2, 3]])
    assert.equal(duelCard(times, site), null);
});

test('Bad fragments cannot supply room, score, date or arbitrary fields', () => {
  for (const hash of [
    '#duel=0.1.1', '#duel=1.2.3.4', '#duel=1.2.2001', '#duel=22.-5.55', '#duel=123.0x4.5',
    '#report=20260229.1.10.0.0', '#report=20261232.1.1.1.1', '#report=20261301.9.1.0.0',
    '#report=20261214.0.86401.1.1', '#report=20261214.9999999.1.1.1', '#report=20261214.12.1.1.1&t=x',
    '#room=x', '#room=' + 'A'.repeat(21), '#room=GOOSE-1234&server=example.org', '#room=<b>123</b>',
  ]) assert.equal(readLink(hash, site), null, hash);
  assert.equal(readLink('#report=20240229.999999.86400.99999.99999', site).best, 86400);
  assert.equal(formatTime(952), '15:52');
  assert.equal(formatTime(86400), '1440:00');
});

test('Web and desktop accept their own whole invitation and reject ambiguous or foreign text', () => {
  const card = roomCard('goose-abcd', site);
  const desktop = roomPacket(site, card.code);
  const full = shareText(card);
  const swift = '🦢 来我的大鹅督察好友房，比比谁先坐直 5 分钟！\n房码 GOOSE-ABCD\n' + card.url;
  for (const value of [full, swift, desktop.text, card.url + '。', 'goose-abcd']) {
    assert.equal(inviteCode(value, site), card.code);
    assert.equal(codeForServer(value, site), card.code);
  }
  for (const value of ['GOOSE-WXYZ ' + card.url, full + '\n' + card.url,
    'https://friends.example/#room=GOOSE-ABCD', site + '/a#room=GOOSE-ABCD', card.url + '?extra=1']) {
    assert.equal(inviteCode(value, site), null);
    assert.throws(() => codeForServer(value, site));
  }
  const url = nativeJoinURL(card);
  assert.deepEqual(incomingInvitation(['app', '--', url]), { code:card.code, url:card.url, server:site });
  assert.equal(nativeJoinURL({ kind:'play' }), '');
  assert.equal(roomCard('BAD CODE', site), null);
});

test('Desktop reports round trip with no identifiers, room or nickname', () => {
  const date = new Date(2026, 11, 14, 12, 0, 0);
  const card = reportPacket(site, date, {
    xp:285, longestStreak:952, perfectParries:3, critiques:1,
    room:'GOOSE-TEST', nickname:'private', userUUID:'private', totalXP:123456
  }, 1);
  assert.equal(card.url, site + '/#report=20261214.285.952.3.1');
  const snapshot = readLink(new URL(card.url).hash, site);
  const { text, ...expected } = card;
  assert.deepEqual(snapshot, expected);
  assert.doesNotMatch(shareText(snapshot) + text, /private|GOOSE-TEST|123456/);
  assert.equal(shareText({kind:'play',url:site + '/#play'}).split('\n').at(-1), site + '/#play');
});

test('All badge levels and reaction titles keep their thresholds', () => {
  const titles = ['工位小鹅', '挺直新星', '墨镜巡逻员', '金冠队长', '发光大鹅'];
  for (const [i, seconds] of [0, 60, 300, 900, 1800].entries()) {
    assert.equal(badgeFor(seconds).title, titles[i]);
    assert.equal(badgeFor(seconds).title, dailyBadge(seconds).title);
    if (i) assert.equal(badgeFor(seconds - 1).title, titles[i-1]);
  }
  assert.deepEqual([239, 240, 360, 560, 850].map(reactionTitle), ['闪电鹅','快手鹅','机灵鹅','淡定鹅','慢热鹅']);
});
