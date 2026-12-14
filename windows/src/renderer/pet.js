const api = window.goose;
const bird = document.querySelector('#goose');
const bubble = document.querySelector('#bubble');
const body = document.body;
let clickTimer, bubbleTimer, smileTimer, ruffleTimer, badgeTimer;
async function loadMascot() {
  const res = await fetch('../../assets/goose.svg');
  if (!res.ok) throw Error('Mascot asset unavailable');
  const svg = new DOMParser().parseFromString(await res.text(), 'image/svg+xml').documentElement;
  if (!svg.querySelector('#pupils')) throw Error('Mascot eyes unavailable');
  svg.setAttribute('width', 640);
  svg.setAttribute('height', 640);
  document.querySelector('#art').replaceChildren(document.importNode(svg, true));
}
// The static PNG underneath also works if the local SVG cannot be decoded.
void loadMascot().catch(() => {});
let press,
  lastX,
  direction = 0,
  strokes = 0,
  lastStroke = 0;
function say(text) {
  clearTimeout(bubbleTimer);
  bubble.textContent = text;
  bubbleTimer = setTimeout(() => (bubble.textContent = ''), 3100);
}
function ruffle(text) {
  say(text);
  body.classList.add('ruffled');
  clearTimeout(ruffleTimer);
  ruffleTimer = setTimeout(() => body.classList.remove('ruffled'), 850);
}
api.cursor(({ cursorX, cursorY, petCenterX, petCenterY }) => {
  const dx = cursorX - petCenterX,
    dy = cursorY - petCenterY;
  const scale = Math.max(55, Math.hypot(dx, dy));
  bird
    .querySelector('#pupils')
    ?.setAttribute(
      'transform',
      'translate(' + (dx / scale) * 14 + ' ' + (dy / scale) * 14 + ')'
    );
});
function render(s) {
  for (const [id, min] of [
    ['shades', 300],
    ['crown', 900],
    ['light', 1800],
  ])
    document.getElementById(id).style.display =
      s.streak >= min ? 'block' : 'none';
  document.querySelector('#bomb').style.display =
    s.phase === 'warning' ? 'block' : 'none';
}
api.observe(render);
api.state().then(render);
api.events((e) => {
  if (e.type === 'badge') {
    body.classList.add('celebrating');
    clearTimeout(badgeTimer);
    badgeTimer = setTimeout(() => body.classList.remove('celebrating'), 3100);
  }
  if (e.type === 'poke' || e.type === 'crit' || e.type === 'honk')
    ruffle(e.text || 'HONK!');
  else if (e.text) say(e.text);
});
function blink() {
  body.classList.add('blink');
  setTimeout(() => body.classList.remove('blink'), 135);
  setTimeout(blink, 2200 + Math.random() * 3800);
}
setTimeout(blink, 2000);
bird.onpointerdown = (e) => {
  if (e.button !== 0) return;
  press = { x: e.screenX, y: e.screenY, drag: false };
  bird.setPointerCapture(e.pointerId);
  void api.action('dragStart');
};
bird.onpointermove = (e) => {
  if (press) {
    if (Math.hypot(e.screenX - press.x, e.screenY - press.y) > 4)
      press.drag = true;
    if (press.drag) void api.action('drag');
    return;
  }
  const dx = e.clientX - lastX;
  lastX = e.clientX;
  if (Math.abs(dx) < 2 || !Number.isFinite(dx)) return;
  const now = performance.now();
  if (now - lastStroke > 900) strokes = 0;
  if (Math.sign(dx) !== direction) {
    direction = Math.sign(dx);
    strokes++;
    lastStroke = now;
  }
  if (strokes < 4) return;
  strokes = 0;
  body.classList.add('smiling');
  say('♥');
  clearTimeout(smileTimer);
  smileTimer = setTimeout(() => body.classList.remove('smiling'), 1100);
};
bird.onpointercancel = () => {
  press = null;
  void api.action('dragEnd');
};
bird.onpointerup = (e) => {
  if (e.button !== 0 || !press) return;
  const dragged = press.drag;
  press = null;
  void api.action('dragEnd');
  if (dragged) return;
  if (clickTimer) {
    clearTimeout(clickTimer);
    clickTimer = null;
    void api.action('honk');
  } else
    clickTimer = setTimeout(() => {
      clickTimer = null;
      void api.action('toggle');
    }, 300);
};
bird.onkeydown = (e) => {
  if (e.key === 'Enter' || e.key === ' ') void api.action('toggle');
};
bird.oncontextmenu = (e) => {
  e.preventDefault();
  void api.action('menu');
};
