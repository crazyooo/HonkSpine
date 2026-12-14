// A tiny three-round timing game. The tap target stays in place. Timing
// starts on an animation frame, never from a precomputed timer deadline.
export const TIMEOUT = 2000;
export function measure(startedAt, now) {
  if (startedAt == null) return { ms:TIMEOUT, reason:'抢跑啦' };
  const delta = Math.round(now - startedAt);
  if (delta >= TIMEOUT) return { ms:TIMEOUT, reason:'超时啦' };
  return { ms:Math.max(1,delta), reason:'' };
}

export function playRoundSet(panel, signal, onFinish) {
  panel.innerHTML = `
    <span class="overline">大鹅反应赛</span><h2 id="modal-title">只在「坐直！」时点</h2>
    <div class="rounds" aria-label="本局三轮"><span>第 1 轮</span><span>第 2 轮</span><span>第 3 轮</span></div>
    <button type="button" id="game-target" data-step="wait">
      <img src="/favicon.svg" alt="" draggable="false">
      <span aria-live="assertive">等口令…</span>
    </button>
    <p class="note">点上方区域或按空格。抢跑、超时都记 2000 毫秒。</p>`;
  const target = panel.querySelector('#game-target');
  const label = target.querySelector('span');
  const rounds = [...panel.querySelectorAll('.rounds span')];
  const scores = [];
  let startedAt, timer, frame, step;
  function display(s, msg) {
    step = s;
    target.dataset.step = s;
    label.textContent = msg;
  }
  function cancel() {
    clearTimeout(timer);
    cancelAnimationFrame(frame);
  }
  function start() {
    if (signal.aborted) return;
    startedAt = null;
    const index = scores.length;
    const delay = 1050 + Math.random() * 1250;
    rounds[index].className = 'active';
    display('wait','等口令…');
    timer = setTimeout(() => {
      if (index || Math.random() < .5) display('wait', ['别动！','坐下？','嘎？'][index]);
      timer = setTimeout(() => {
        frame = requestAnimationFrame(() => {
          display('go','坐直！');
          startedAt = performance.now();
          timer = setTimeout(() => hit(true), TIMEOUT);
        });
      }, delay * .48);
    }, delay * .52);
  }
  function hit(timedOut = false) {
    if (!['wait','go'].includes(step) || signal.aborted) return;
    const {ms,reason} = measure(startedAt, timedOut ? Infinity : performance.now());
    cancel();
    const slot = rounds[scores.length];
    scores.push(ms);
    slot.className = 'done';
    slot.textContent = ms + ' ms';
    display(reason ? 'penalty' : 'result', reason || ms + ' ms');
    timer = setTimeout(() => scores.length === 3 ? onFinish(scores) : start(), 740);
  }
  target.addEventListener('pointerdown', e => {
    if (e.isPrimary && e.button === 0) hit();
  }, {signal});
  target.addEventListener('keydown', e => {
    if (e.code !== 'Space' && e.key !== 'Enter') return;
    e.preventDefault();
    if (!e.repeat) hit();
  }, {signal});
  target.addEventListener('click', e => {
    // A WebKit mouse click moves focus back to the dialog. Keep Space and
    // Enter working on the next round, without counting a pointer twice.
    target.focus({preventScroll:true});
    if (e.detail === 0) hit(); // Screen-reader activation without a pointer.
  }, {signal});
  document.addEventListener('visibilitychange', () => {
    if (document.hidden && ['wait','go'].includes(step)) {
      cancel();
      display('hidden','已暂停');
    } else if (!document.hidden && step === 'hidden') start();
  }, {signal});
  signal.addEventListener('abort',cancel,{once:true});
  target.focus({preventScroll:true});
  start();
}
