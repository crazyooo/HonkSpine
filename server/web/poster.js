// Shared by the website and the packaged Windows app. No remote images, fonts,
// analytics or QR services. A card only contains values deliberately set here.
import qrcode from './qr.js';

const ink = '#142e29', paper = '#fffaf0', mint = '#54e5ad', gold = '#ffb63e';
const fonts = '"PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", sans-serif';
const display = '"Arial Black", "Avenir Next", "Segoe UI", ' + fonts;
let goose;

export function badgeFor(seconds) {
  if (seconds >= 1800) return { title:'发光大鹅', line:'今日已发光，起身溜达一圈。' };
  if (seconds >= 900) return { title:'金冠队长', line:'皇冠戴稳了，等你来挑战！' };
  if (seconds >= 300) return { title:'墨镜巡逻员', line:'今天的工位，归我巡逻。' };
  if (seconds >= 60) return { title:'挺直新星', line:'坐直一分钟，气势八米八。' };
  return { title:'工位小鹅', line:'第一局，先和我比个 60 秒？' };
}

export function reactionTitle(ms) {
  return ms < 240 ? '闪电鹅' : ms < 360 ? '快手鹅' : ms < 560 ? '机灵鹅' : ms < 850 ? '淡定鹅' : '慢热鹅';
}

export function formatTime(seconds) {
  return [Math.floor(seconds / 60), seconds % 60].map(n => String(n).padStart(2, '0')).join(':');
}

function qr(ctx, url, x, y, width) {
  const code = qrcode(0, 'M');
  code.addData(url);
  code.make();
  const count = code.getModuleCount();
  // Four whole blank modules on every edge. Paint at integer coordinates.
  const pitch = Math.floor(width / (count + 8));
  if (pitch < 2) throw new Error('网址太长，请改用复制链接');
  const margin = Math.floor((width - count * pitch) / 2);
  ctx.fillStyle = '#fff';
  ctx.fillRect(x, y, width, width);
  ctx.fillStyle = ink;
  for (let r = 0; r < count; r++) {
    for (let c = 0; c < count; c++) {
      if (code.isDark(r, c)) ctx.fillRect(x + margin + c * pitch, y + margin + r * pitch, pitch, pitch);
    }
  }
}

function box(ctx, x, y, w, h, radius, fill, border = 0) {
  ctx.beginPath();
  ctx.roundRect(x, y, w, h, radius);
  ctx.fillStyle = fill;
  ctx.fill();
  if (border) {
    ctx.strokeStyle = ink;
    ctx.lineWidth = border;
    ctx.stroke();
  }
}

function label(ctx, text, x, y, size, maxWidth, color = ink, options = {}) {
  ctx.save();
  ctx.translate(x, y);
  if (options.tilt) ctx.transform(1, 0, -.10, 1, 0, 0);
  ctx.font = (options.light ? '650 ' : '900 ') + size + 'px ' + (options.num ? display : fonts);
  ctx.fillStyle = color;
  ctx.textBaseline = 'middle';
  ctx.textAlign = options.center ? 'center' : 'left';
  // Constrain even long self-hosted codes and wide fallback fonts.
  ctx.fillText(text, 0, 0, maxWidth);
  if (options.fat) {
    ctx.lineWidth = size * .032;
    ctx.strokeStyle = color;
    ctx.lineJoin = 'round';
    ctx.strokeText(text, 0, 0, maxWidth);
  }
  ctx.restore();
}

function star(ctx, x, y, size, fill) {
  ctx.save();
  ctx.translate(x, y);
  ctx.beginPath();
  ctx.moveTo(0, -size);
  for (let i = 0; i < 4; i++) {
    ctx.quadraticCurveTo(size * .13, -size * .13, size, 0);
    ctx.rotate(Math.PI / 2);
  }
  ctx.closePath();
  ctx.fillStyle = fill;
  ctx.fill();
  ctx.lineWidth = 6;
  ctx.strokeStyle = ink;
  ctx.stroke();
  ctx.restore();
}

function artwork() {
  if (!goose) {
    const img = new Image();
    goose = new Promise((resolve, reject) => {
      img.onload = () => resolve(img);
      img.onerror = () => { goose = null; reject(new Error('大鹅插画加载失败，请重试')); };
      img.src = new URL('./goose.png', import.meta.url).href;
    });
  }
  return goose;
}

export async function drawPoster(canvas, card) {
  const img = await artwork();
  const duel = card.kind === 'duel', room = card.kind === 'room', play = card.kind === 'play';
  const badge = badgeFor(card.best);
  const title = play ? '手比鹅快吗？' : room ? '来当我的工位搭子！' : duel ? '我是' + reactionTitle(card.score) + '！' : badge.title;
  const hue = play ? '#55e5ad' : duel ? '#ffca54' : room ? '#9fddfa' : mint;
  const upper = room ? '好友房邀请函' : duel || play ? '大鹅反应赛' :
    card.date.slice(0,4) + '.' + card.date.slice(4,6) + '.' + card.date.slice(6);
  const leftLabel = play ? '只在我喊' : room ? '挑战目标' : duel ? '我的反应成绩' : '今日最长连击';
  const big = play ? '坐直！' : room ? '05:00' : duel ? String(card.score) : formatTime(card.best);
  canvas.width = 1080;
  canvas.height = 1440;
  const ctx = canvas.getContext('2d');
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  ctx.fillStyle = hue;
  ctx.fillRect(0, 0, 1080, 1440);

  // Screen print dots and an inset, die-cut ticket.
  ctx.fillStyle = 'rgba(20,46,41,.14)';
  for (let y = 0; y < 1440; y += 22)
    for (let x = (y % 44) / 2; x < 1080; x += 22) {
      ctx.beginPath();
      ctx.arc(x, y, 3, 0, Math.PI * 2);
      ctx.fill();
    }
  box(ctx, 57, 62, 984, 1344, 46, ink);
  box(ctx, 46, 46, 984, 1344, 46, paper, 8);
  label(ctx, 'HonkSpine', 98, 126, 53, 325, ink, { tilt:true, num:true, fat:true });
  label(ctx, '大鹅督察', 437, 128, 35, 165, ink, { fat:true });
  label(ctx, upper, 818, 130, 36, 300, ink, { num:true, center:true });
  box(ctx, 46, 193, 984, 6, 0, ink);

  ctx.save();
  ctx.beginPath();
  ctx.rect(51,199,974,635);
  ctx.clip();
  ctx.fillStyle = hue;
  ctx.fillRect(51,199,974,635);
  ctx.translate(744,589);
  for (let i = 0; i < 24; i++) {
    ctx.rotate(Math.PI / 12);
    ctx.fillStyle = 'rgba(255,255,255,.23)';
    ctx.beginPath(); ctx.moveTo(0,0); ctx.lineTo(-54, -835); ctx.lineTo(43,-835); ctx.fill();
  }
  ctx.restore();
  label(ctx, title, 97, 301, room ? 84 : 95, 875, ink, { tilt:true, fat:true });
  label(ctx, leftLabel, 100, 470, 39, 360, ink, { fat:true });
  label(ctx, big, 87, 605, duel ? 153 : 139, 413, ink, { num:true, tilt:true, fat:true });
  const unit = play ? '才 能 点' : duel ? '毫秒   /   MS' : '分  :  秒';
  box(ctx, 97, 710, 288, 74, 37, ink);
  label(ctx, unit, 241, 749, 33, 264, paper, { center:true });
  ctx.save();
  ctx.translate(752,598);
  ctx.rotate(.045);
  ctx.drawImage(img, -248,-247,502,502);
  ctx.restore();
  star(ctx, 454, 407, 36, paper);
  star(ctx, 942, 415, 32, duel ? mint : gold);
  star(ctx, 478, 744, 24, paper);
  box(ctx, 46, 850, 984, 6, 0, ink);
  if (play) {
    label(ctx, '三轮比手速，小心假口令。', 540, 932, 55, 856, ink, {center:true,fat:true});
    label(ctx, '抢跑或超时，算你 2000 毫秒！', 540, 1013, 36, 860, '#3f635b', {center:true});
  } else if (room) {
    label(ctx, '好友房口令', 101, 963, 39, 224, ink, {fat:true});
    label(ctx, card.code, 661, 965, 80, 610, ink, { num:true, center:true, fat:true });
  } else {
    const values = duel ? card.times : [card.xp, card.parries, card.crits];
    const labels = duel ? ['第 1 轮 · ms', '第 2 轮 · ms', '第 3 轮 · ms'] : ['今日 XP','极限招架','被嘎次数'];
    labels.forEach((l, i) => {
      const mid = 220 + i * 317;
      label(ctx, l, mid, 922, 33, 260, '#3f635b', { center:true, light:true });
      label(ctx, String(values[i]), mid, 1001, 68, 270, ink, {num:true, center:true, fat:true});
      if (i) box(ctx, mid - 159, 913, 3, 104, 0, '#c8d2c8');
    });
  }
  ctx.save();
  ctx.setLineDash([13, 16]);
  ctx.beginPath(); ctx.moveTo(66,1083); ctx.lineTo(1014,1083);
  ctx.strokeStyle = ink; ctx.lineWidth = 4; ctx.stroke();
  ctx.restore();
  for (const x of [46,1030]) {
    ctx.beginPath(); ctx.arc(x,1083,21,0,Math.PI*2);
    ctx.fillStyle = hue; ctx.fill(); ctx.lineWidth=6; ctx.strokeStyle=ink; ctx.stroke();
  }
  const tagline = play ? '扫码开玩，来下战书！' : room ? '谁先坐直五分钟？' : duel ? '你能比我更快吗？' : badge.line;
  const cta = play ? '免安装 · 不用摄像头' : room ? '扫码进好友房' : duel ? '扫码挑战我' : '扫码看战报，来比一局';
  label(ctx, tagline, 99, 1183, 46, 615, ink, { fat:true });
  label(ctx, cta + '  →', 99, 1271, 37, 618, ink);
  label(ctx, new URL(card.url).host, 99, 1337, 29, 610, '#486259', {num:true,light:true});
  // Keep the finder patterns clear of decorative outlines, even in a thumbnail.
  box(ctx, 722, 1100, 278, 276, 12, '#fff');
  qr(ctx, card.url, 728, 1105, 266);
  return canvas;
}
