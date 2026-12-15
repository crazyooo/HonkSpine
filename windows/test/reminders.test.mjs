import test from 'node:test';
import assert from 'node:assert/strict';
import { ReminderSession } from '../src/core/reminders.js';

function fixture() {
  const events = [];
  const ui = {
    showAlerts(corner, closed, preview, ready) { events.push({ corner, closed, preview, ready }); },
    closeAlerts() {},
  };
  const clock = {
    setTimeout(callback, ms) {
      assert.equal(ms, 7500);
      return callback;
    },
    clearTimeout() {},
  };
  const session = new ReminderSession(ui, () => {}, clock);
  return { events, session };
}

test('静音预览只能关闭，不改积分、休战或校准，并且会自动结束', () => {
  const { events, session } = fixture();
  assert.equal(session.show(true, '塌腰', true), true);
  events[0].ready();
  assert.equal(session.accepts('dismiss'), true);
  session.confirmBreak(true);
  for (const action of ['bribe', 'truce', 'calibrate', 'eyes', 'join', 'confirmBreak'])
    assert.equal(session.accepts(action), false);
  session.timer();
  assert.equal(session.current, null);
  assert.equal(session.accepts('dismiss'), false);
});

test('真实提醒优先，旧预览的计时器和异步关闭不能清掉新提醒', () => {
  const { events, session } = fixture();
  session.show(false, '塌腰', true);
  events[0].ready();
  const expire = session.timer;
  session.show(true, '歪头');
  assert.equal(session.show(false, '塌腰', true), false);
  events[0].closed();
  expire();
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
  const expire = session.timer;
  session.close();
  session.show(false, '塌腰', true);
  events[0].ready();
  events[0].closed();
  expire();
  assert.equal(session.current?.corner, false);
  assert.ok(!session.current.previewReady);
  events[1].ready();
  session.timer();
  assert.equal(session.current, null);
});

test('慢启动不缩短预览，旧的超时与重复就绪事件不能打断或延长演示', () => {
  const { events, session } = fixture();
  session.show(false, '塌腰', true);
  const loadingTimeout = session.timer;
  events[0].ready();
  const visibleTimeout = session.timer;
  assert.notEqual(visibleTimeout, loadingTimeout);
  loadingTimeout();
  assert.equal(session.current.previewReady, true);
  events[0].ready();
  assert.equal(session.timer, visibleTimeout);
  visibleTimeout();
  assert.equal(session.current, null);
});

test('未能显示的预览也会超时，晚到的就绪事件无法重启它', () => {
  const { events, session } = fixture();
  session.show(true, '塌腰', true);
  session.timer();
  events[0].ready();
  assert.equal(session.timer, null);
  assert.equal(session.current, null);
});
