import test from 'node:test';
import assert from 'node:assert/strict';
import { ReminderSession } from '../src/core/reminders.js';

function fixture() {
  const events = [];
  const ui = {
    showAlerts(corner, closed, preview) { events.push({ corner, closed, preview }); },
    closeAlerts() {},
  };
  const clock = {
    setTimeout(callback, ms) {
      assert.equal(ms, 7500);
      events.at(-1).expire = callback;
      return 1;
    },
    clearTimeout() {},
  };
  return { events, session: new ReminderSession(ui, () => {}, clock) };
}

test('静音预览只能关闭，不改积分、休战或校准，并且会自动结束', () => {
  const { events, session } = fixture();
  assert.equal(session.show(true, '塌腰', true), true);
  assert.equal(session.accepts('dismiss'), true);
  session.confirmBreak(true);
  for (const action of ['bribe', 'truce', 'calibrate', 'eyes', 'join', 'confirmBreak'])
    assert.equal(session.accepts(action), false);
  events[0].expire();
  assert.equal(session.current, null);
  assert.equal(session.accepts('dismiss'), false);
});

test('真实提醒优先，旧预览的计时器和异步关闭不能清掉新提醒', () => {
  const { events, session } = fixture();
  session.show(false, '塌腰', true);
  session.show(true, '歪头');
  assert.equal(session.show(false, '塌腰', true), false);
  events[0].closed();
  events[0].expire();
  assert.deepEqual(session.current, { corner: true, reason: '歪头', preview: false });
  for (const action of ['confirmBreak', 'truce', 'calibrate', 'dismiss'])
    assert.equal(session.accepts(action), true);
  assert.equal(session.accepts('join'), false);
  events[1].closed();
  assert.equal(session.current, null);
});

test('每轮提醒都要单独确认花费，取消后不能扣分', () => {
  const { session } = fixture();
  session.show(false, '塌腰');
  assert.equal(session.accepts('bribe'), false);
  session.confirmBreak(true);
  assert.equal(session.accepts('bribe'), true);
  session.confirmBreak(false);
  assert.equal(session.accepts('bribe'), false);
  session.confirmBreak(true);
  session.show(true, '高低肩');
  assert.equal(session.accepts('bribe'), false);
});

test('连续两次预览分别管理关闭操作', () => {
  const { events, session } = fixture();
  session.show(true, '塌腰', true);
  session.close();
  session.show(false, '塌腰', true);
  events[0].closed();
  events[0].expire();
  assert.equal(session.current?.corner, false);
  events[1].expire();
  assert.equal(session.current, null);
});
