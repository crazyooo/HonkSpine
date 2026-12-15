import { badgeFor, drawPoster, formatTime, reactionTitle } from './poster.js';
import { readLink, roomCard, inviteCode, nativeJoinURL, duelCard, shareText } from './share.js';
import { playRoundSet } from './game.js';

const $ = (selector, root = document) => root.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const origin = location.origin;
const site = { kind:'play', url:origin + '/#play' };
const dialog = $('#modal');
const panel = $('#panel');
const notice = $('#notice');
const release = $('#release').href;
const isOfficial = release === 'https://github.com/crazyooo/HonkSpine/releases/latest';
const version = '0.5.1';
const isMobile = matchMedia('(pointer:coarse)').matches && !/Windows/.test(navigator.userAgent);
let surface, noticeTimer, pendingInvite;

function notify(text) {
  clearTimeout(noticeTimer);
  (dialog.open ? dialog : document.body).append(notice);
  notice.textContent = text;
  notice.hidden = false;
  noticeTimer = setTimeout(() => { notice.hidden = true; }, 3200);
}

function display(template, wide = false) {
  surface?.abort();
  surface = new AbortController();
  notice.hidden = true;
  dialog.classList.toggle('wide', wide);
  // Templates are constant, owned markup. All external text uses textContent.
  panel.innerHTML = template;
  if (!dialog.open) dialog.showModal();
  dialog.scrollTop = 0;
  $('#close').focus({preventScroll:true});
  return surface.signal;
}

function close() {
  surface?.abort();
  pendingInvite = null;
  if (dialog.open) dialog.close();
  if (/^#(play|poster|stickers|download|preview|room=|duel=|report=)/.test(location.hash))
    history.replaceState(null, '', location.pathname + location.search);
}

$('#close').onclick = close;
dialog.oncancel = e => { e.preventDefault(); close(); };
dialog.onclick = e => {
  if (e.target !== dialog) return;
  const rect = dialog.getBoundingClientRect();
  if (e.clientX < rect.left || e.clientX > rect.right || e.clientY < rect.top || e.clientY > rect.bottom) close();
};

async function copy(text, success = '已复制，发给朋友吧！') {
  const source = surface;
  try {
    await navigator.clipboard.writeText(text);
    notify(success);
  } catch {
    if (surface !== source) return;
    if (!dialog.open) display('<h2 id="modal-title">复制分享内容</h2>');
    $('#manual')?.remove();
    const field = document.createElement('textarea');
    field.id = 'manual';
    field.readOnly = true;
    field.setAttribute('aria-label','请手动复制下方内容');
    field.value = text;
    panel.append(field);
    field.focus();
    field.select();
    field.scrollIntoView({block:'nearest'});
    notify('浏览器没有剪贴板权限，请手动复制');
  }
}

async function send(card, file) {
  const text = shareText(card);
  if (!navigator.share) return copy(text);
  try {
    if (file && navigator.canShare?.({files:[file]})) {
      await navigator.share({files:[file], title:'大鹅督察', text});
    } else {
      await navigator.share({title:'大鹅督察',text:text.slice(0,text.lastIndexOf('\n')),url:card.url});
    }
  } catch (e) {
    if (e.name !== 'AbortError') await copy(text);
  }
}
all('[data-share-site]').forEach(b => b.onclick = () => showCard(site));

function desktopPreview(initial) {
  const signal = display(`
    <div class="demo">
      <span class="overline">HONKSPINE · 桌面版预览</span>
      <h2 id="modal-title">大鹅会怎么提醒你？</h2>
      <div class="demo-tabs" role="group" aria-label="切换桌面演示">
        <button data-demo="desk">指挥台</button>
        <button data-demo="full">全屏提醒</button>
        <button data-demo="corner">角落提醒</button>
      </div>
      <div class="demo-screen">
        <a href="/console.png?v=${version}" target="_blank" rel="noopener" aria-label="打开指挥台原图">
          <img src="/console.png?v=${version}" alt="指挥台示例。左侧开启摄像头和校准工位，右侧查看今日连击、开关醒目模式、选择提醒方式和开始颈椎操。">
        </a>
        <div class="demo-shade" hidden>
          <div class="demo-alert">
            <div>
              <i class="demo-goose" aria-hidden="true"><img src="/goose.png" alt=""></i>
              <div><b>大鹅暴击</b><strong>坐直啦！</strong><span>腰背慢慢挺起，肩膀放松。</span></div>
            </div>
            <label for="demo-meter">坐直保持 2 秒，自动解除</label>
            <progress id="demo-meter" value="0" max="2"></progress>
            <button id="demo-recover">模拟坐直 2 秒</button>
          </div>
        </div>
      </div>
      <p id="demo-hint" role="status"></p>
      <div class="duo">
        <a class="btn primary" href="#download">下载桌面版</a>
        <button class="btn" id="demo-copy">复制预览链接</button>
      </div>
    </div>`, true);
  const frame = $('.demo-screen'), shade = $('.demo-shade');
  const meter = $('#demo-meter'), recover = $('#demo-recover'), hint = $('#demo-hint');
  // Reuse the site's own illustration without duplicating any interactive IDs.
  const goose = $('#pupils')?.ownerSVGElement.cloneNode(true);
  if (goose) {
    $('#pupils', goose).removeAttribute('transform');
    for (const part of goose.querySelectorAll('[id]')) {
      part.setAttribute('class', 'demo-' + part.id);
      part.removeAttribute('id');
    }
    goose.removeAttribute('id');
    const smile = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    smile.setAttribute('class', 'demo-smile');
    smile.setAttribute('d', 'M214 190 Q244 144 268 190 M306 194 Q340 142 376 194');
    smile.setAttribute('fill', 'none');
    smile.setAttribute('stroke-width', '14');
    goose.appendChild(smile);
    $('.demo-goose').replaceChildren(goose);
  }
  function setHolding(holding) {
    shade.classList.toggle('holding', holding);
    $('.demo-alert b').textContent = holding ? '姿势到位' : '大鹅暴击';
    $('.demo-alert strong').textContent = holding ? '保持住！' : '坐直啦！';
    $('.demo-alert span').textContent = holding ? '肩膀放松，保持自然呼吸。' : '腰背慢慢挺起，肩膀放松。';
    $('.demo-alert label').textContent = holding ? '很好，保持现在的姿势' : '坐直保持 2 秒，自动解除';
  }
  const tabs = all('[data-demo]');
  let mode, animation;
  function show(name) {
    cancelAnimationFrame(animation);
    mode = name;
    frame.dataset.mode = name;
    for (const tab of tabs) tab.setAttribute('aria-pressed', String(tab.dataset.demo === name));
    meter.value = 0;
    setHolding(false);
    recover.textContent = '模拟坐直 2 秒';
    recover.removeAttribute('aria-disabled');
    shade.hidden = name === 'desk';
    $('a', frame).inert = name !== 'desk';
    hint.textContent = {
      desk:'点图片看大图。切到「全屏提醒」或「角落提醒」试一试。网页演示不用摄像头。',
      full:'醒目模式会在所有屏幕亮起红边。坐直变绿，稳住 2 秒收起。这里仅模拟，不开摄像头。',
      corner:'小卡片留在角落，打字不会被打断。点「模拟坐直」试一试，不用开摄像头。'
    }[name];
  }
  for (const tab of tabs) tab.onclick = () => {
    show(tab.dataset.demo);
    history.replaceState(null, '', '#preview' + (mode === 'desk' ? '' : '=' + mode));
  };
  recover.onclick = () => {
    if (recover.hasAttribute('aria-disabled')) return;
    recover.setAttribute('aria-disabled', 'true');
    setHolding(true);
    recover.textContent = '正在模拟坐直…';
    const start = performance.now();
    const tick = now => {
      if (signal.aborted) return;
      meter.value = (now - start) / 1000;
      if (meter.value < 2) animation = requestAnimationFrame(tick);
      else {
        tabs.find(tab => tab.dataset.demo === mode).focus({ preventScroll: true });
        shade.hidden = true;
        $('a', frame).inert = false;
        hint.textContent = '坐直了，提醒已收起！点上方的提醒方式可以再试一次。';
      }
    };
    animation = requestAnimationFrame(tick);
  };
  signal.addEventListener('abort', () => cancelAnimationFrame(animation), { once:true });
  $('#demo-copy').onclick = () => copy('这只鹅一出现，你是不是也坐直了？不用开摄像头，点这里试试。\n' +
    origin + '/#preview' + (mode === 'desk' ? '' : '=' + mode));
  show(initial || 'desk');
}

function downloads(invite = pendingInvite) {
  display(`<span class="overline">HONKSPINE · FREE</span>
    <h2 id="modal-title">领一只大鹅回工位</h2>
    <p id="download-intro">选一个适合你电脑的版本。安装后打开指挥台，按提示校准坐姿。</p>
    <div class="actions" id="packages">
      <a class="btn download-item" id="mac"><svg class="icon"><use href="#art-apple"/></svg><span>下载 macOS 版<small>Apple 芯片 · macOS 14+ · ZIP</small></span><svg class="icon"><use href="#art-download"/></svg></a>
      <a class="btn download-item" id="win"><svg class="icon"><use href="#art-win-icon"/></svg><span>下载 Windows 安装版<small>Windows 10 / 11 · x64 · EXE</small></span><svg class="icon"><use href="#art-download"/></svg></a>
      <a class="btn download-item" id="portable"><svg class="icon"><use href="#art-win-icon"/></svg><span>Windows 免安装版<small>直接运行 · 粘贴房码加入 · x64</small></span><svg class="icon"><use href="#art-download"/></svg></a>
    </div>
    <a class="plain" id="try-desktop" href="#preview">先看看大鹅怎么提醒我 →</a>
    <button class="plain" id="copy-download">复制下载链接，发到电脑</button>
    <div class="under"><p class="note">个人开源项目，安装包未做商业签名或 Apple 公证。请确认下载来源和文件校验值后再安装。</p>
    <a class="plain" id="all-releases" rel="noopener" target="_blank">版本说明与文件校验值 ↗</a></div>`);
  const base = 'https://github.com/crazyooo/HonkSpine/releases/download/v' + version + '/';
  const urls = {
    mac:'HonkSpine-v' + version + '-macOS-arm64.zip',
    win:'HonkSpine-Setup-' + version + '-x64.exe',
    portable:'HonkSpine-Portable-' + version + '-x64.exe'
  };
  $('#all-releases').href = release;
  for (const [key, value] of Object.entries(urls)) $('#' + key).href = isOfficial ? base + value : release;
  const primary = /Windows/.test(navigator.userAgent) ? $('#win') : $('#mac');
  if (!isMobile) {
    primary.classList.add('primary');
    $('#packages').prepend(primary);
  }
  const copyLink = $('#copy-download');
  if (invite) {
    $('#try-desktop').hidden = true;
    $('#download-intro').textContent = '安装后，在指挥台点「邀朋友」，粘贴邀请并确认加入 ' + invite.code + '。';
    copyLink.textContent = '复制邀请到电脑 · ' + invite.code;
  } else if (isMobile) {
    $('#download-intro').textContent = '这是电脑上的桌面宠物。复制链接发到电脑，或先在手机上玩一局反应赛。';
  }
  copyLink.onclick = () => copy(invite ? shareText(invite) : '大鹅督察桌面版\n' + origin + '/#download');
  if (isMobile) {
    copyLink.className = 'btn primary';
    $('#packages').prepend(copyLink);
  }
}
all('[data-download]').forEach(b => b.onclick = e => { e.preventDefault(); downloads(); });

function showCard(card, opponent) {
  const room = card.kind === 'room', duel = card.kind === 'duel', play = card.kind === 'play';
  pendingInvite = room ? card : null;
  const signal = display(`<div class="pair">
    <img class="card" alt="正在生成大鹅海报">
    <div><span class="overline"></span>
      <h2 id="modal-title"></h2>
      <strong class="result-score"></strong>
      <p id="verdict"></p>
      <div class="actions">
        <a class="btn primary" id="entry"></a>
        <button class="btn" id="copy-card"></button>
        <div class="duo"><button class="btn" id="save-poster" disabled>保存海报</button>
        <button class="btn" id="send-card" disabled>分享图片</button></div>
      </div>
      <p class="note" id="extra"></p>
      <button id="card-download" class="plain">免费领养桌面大鹅 →</button>
    </div>
  </div>`, true);
  const title = $('#modal-title'), entry = $('#entry'), verdict = $('#verdict'), extra = $('#extra');
  const header = $('.overline',panel), img = $('.card',panel), share = $('#send-card'), save = $('#save-poster');
  const textCopy = $('#copy-card'), score = $('.result-score',panel);
  const cta = $('#card-download');
  cta.onclick = () => downloads();
  score.hidden = true;
  if (room) {
    header.textContent = '好友房邀请';
    title.textContent = card.code;
    title.classList.add('code');
    verdict.textContent = '来比比谁先坐直 5 分钟。拿到房码就能查看或加入，请只发给想邀请的人。';
    entry.textContent = isMobile ? '复制邀请，发到电脑' : '用桌面版打开';
    if (isMobile) entry.onclick = () => copy(shareText(card));
    else {
      entry.href = nativeJoinURL(card);
      entry.onclick = () => { extra.textContent = '没有打开？请安装新版，或在桌面版「邀朋友」里粘贴房码。'; };
    }
    const copyCode = () => copy(card.code,'房码已复制，粘贴到桌面版即可');
    if (isMobile) {
      textCopy.textContent = '复制房码';
      textCopy.onclick = copyCode;
    } else {
      const group = document.createElement('div');
      group.className = 'duo';
      const code = document.createElement('button');
      code.className = 'btn';
      code.id = 'copy-code';
      code.textContent = '复制房码';
      code.onclick = copyCode;
      textCopy.textContent = '复制完整邀请';
      textCopy.onclick = () => copy(shareText(card));
      textCopy.before(group);
      group.append(textCopy, code);
    }
    const more = document.createElement('button');
    more.className = 'plain';
    more.textContent = '先看好友房排名 →';
    more.onclick = () => {
      close();
      changeScope(card.code);
      $('#leaderboard').scrollIntoView();
    };
    cta.before(more);
    cta.textContent = '尚未安装？下载桌面版 →';
    extra.textContent = '桌面版会在你确认后加入。便携版请粘贴房码。';
  } else {
    entry.href = '#play';
    entry.onclick = e => { e.preventDefault(); startScreen(opponent); };
    if (play) {
      header.textContent = '大鹅反应赛 · 邀请挑战';
      title.textContent = '群里谁的手最快？';
      verdict.textContent = '发个链接，或者把海报丢进群里。朋友打开就能玩，三轮结束还能带着成绩回来挑战你。';
      extra.textContent = '不需要注册、安装或打开摄像头。';
      entry.textContent = '我先玩一局';
      textCopy.textContent = '复制邀请文案和链接';
      cta.textContent = '领 6 张大鹅表情包 →';
      cta.onclick = () => { location.hash = 'stickers'; };
    } else if (duel) {
      header.textContent = '大鹅反应赛 · 三轮平均';
      title.textContent = reactionTitle(card.score);
      score.hidden = false;
      score.textContent = card.score + ' ms';
      const faster = opponent ? opponent.score - card.score : 0;
      verdict.textContent = opponent
        ? (faster === 0 ? '你们打平了！' : '你比朋友' + (faster > 0 ? '快 ' : '慢 ') + Math.abs(faster) + ' 毫秒。')
        : '三轮成绩 ' + card.times.join(' / ') + ' 毫秒';
      extra.textContent = '网页成绩仅供娱乐，不计入桌面排行。';
      entry.textContent = '再来一局';
      textCopy.textContent = '复制挑战链接';
    } else {
      header.textContent = '好友的桌面战报';
      title.textContent = badgeFor(card.best).title;
      verdict.textContent = '最长连击 ' + formatTime(card.best) + '，获得 ' + card.xp + ' XP，招架 ' + card.parries + ' 次，挨嘎 ' + card.crits + ' 次。';
      extra.textContent = '来自朋友的匿名分享，成绩由本地生成。';
      entry.textContent = '先试试我的反应';
      textCopy.textContent = '复制战报链接';
      cta.textContent = '下载桌面版，挑战这份战报 →';
    }
    textCopy.onclick = () => copy(shareText(card));
    if (duel || play) {
      entry.classList.remove('primary');
      textCopy.classList.add('primary');
      entry.before(textCopy);
    }
  }
  if (entry.tagName === 'A' && !entry.hasAttribute('href')) {
    entry.setAttribute('role','button');
    entry.tabIndex = 0;
    entry.onkeydown = e => {
      if (e.key === 'Enter' || e.code === 'Space') { e.preventDefault(); entry.click(); }
    };
  }
  const canvas = document.createElement('canvas');
  drawPoster(canvas, card).then(() => {
    if (signal.aborted) return;
    canvas.toBlob(blob => {
      if (signal.aborted || !blob) return;
      const temp = URL.createObjectURL(blob);
      signal.addEventListener('abort', () => URL.revokeObjectURL(temp), {once:true});
      img.src = temp;
      img.alt = title.textContent + ' · 扫描图中二维码查看';
      const filename = 'HonkSpine-' + card.kind + '.png';
      save.disabled = false;
      save.onclick = () => {
        const a = document.createElement('a');
        a.href = temp;
        a.download = filename;
        a.click();
        if (isMobile) notify('无法保存时，长按海报存图');
      };
      share.disabled = false;
      if (navigator.share) {
        const file = new File([blob], filename, {type:'image/png'});
        if (!navigator.canShare?.({files:[file]})) share.textContent = '分享链接';
        share.onclick = () => send(card, file);
      } else if (navigator.clipboard?.write && window.ClipboardItem) {
        share.textContent = '复制图片';
        share.onclick = async () => {
          try {
            await navigator.clipboard.write([new ClipboardItem({'image/png':blob})]);
            notify('海报已复制，去粘贴吧！');
          } catch { notify('无法复制图片，请点「保存海报」'); }
        };
      } else share.hidden = true;
    }, 'image/png');
  }).catch(() => {
    if (signal.aborted) return;
    img.src = '/goose.png';
    img.alt = '大鹅督察';
    save.closest('.duo').hidden = true;
    extra.textContent = '海报暂时没生成，仍可复制文字。';
  });
}

function startScreen(opponent) {
  display(`<span class="overline">大鹅反应赛 · 3 轮</span>
    <h2 id="modal-title">你比鹅反应快吗？</h2>
    <img id="start-art" src="/goose.png" width="140" height="140" alt="">
    <p id="challenge-info"></p>
    <p>只在绿色「坐直！」出现时点一下，或按空格。小心假口令！三轮平均用时越短越好。</p>
    <div class="actions"><button class="btn primary" id="start">开始挑战</button></div>
    <p class="note">抢跑、超时记 2000 毫秒。只测手速，不用摄像头。</p>`);
  if (opponent) {
    $('#modal-title').textContent = '朋友向你下了战书！';
    $('#challenge-info').textContent = '对手的平均成绩是 ' + opponent.score + ' 毫秒。';
  } else $('#challenge-info').hidden = true;
  $('#start').onclick = () => {
    const signal = display('');
    playRoundSet(panel, signal, times => {
      const result = duelCard(times,origin);
      // Copying the browser address must send the new score, never an old invite.
      history.replaceState(null, '', result.url);
      showCard(result, opponent);
    });
  };
  $('#start').focus({preventScroll:true});
}
all('[data-play]').forEach(b => b.onclick = e => { e.preventDefault(); startScreen(); });

// The goose watches the pointer. Nothing is recorded, even on touch screens.
const mascot = $('.mascot'), stage = $('.stage'), bubble = $('.squawk span');
let tease, cursorFrame, line = 0;
if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
  window.addEventListener('pointermove', e => {
    if (cursorFrame || document.hidden || dialog.open || e.pointerType === 'touch') return;
    cursorFrame = requestAnimationFrame(() => {
      cursorFrame = null;
      const rect = mascot.getBoundingClientRect();
      const x = e.clientX - rect.left - rect.width * .45;
      const y = e.clientY - rect.top - rect.height * .29;
      const d = Math.max(180,Math.hypot(x,y));
      $('#pupils').setAttribute('transform', 'translate(' + (x/d*7+4) + ' ' + (y/d*6-3) + ')');
    });
  }, {passive:true});
}
mascot.onclick = () => {
  const lines = ['你刚刚是不是坐直了？','别光戳我，肩膀放松！','下巴都快敲到空格了。','起来溜达一圈，嘎！'];
  bubble.textContent = lines[line++ % lines.length];
  stage.classList.add('honking');
  clearTimeout(tease);
  tease = setTimeout(() => { bubble.textContent = '嘎！'; stage.classList.remove('honking'); },3200);
};

const modes = {
  focus:['大鹅值班中','连击时间','05:00','解锁墨镜！'],
  warn:['大鹅警觉','离挨嘎还剩','00:15','小心驼背！'],
  parry:['大鹅夸夸','持续坐直','00:02','极限招架！']
};
all('.chapters button').forEach(btn => btn.onclick = () => {
  const phase = btn.dataset.phase;
  all('.chapters button').forEach(other => other.setAttribute('aria-pressed',String(other === btn)));
  $('.monitor').dataset.phase = phase;
  ['.monitor-title b','.clock-label','.clock','.loot'].forEach((key,i) => $(key).textContent = modes[phase][i]);
});

const today = new Date();
const stamp = [today.getFullYear(),String(today.getMonth()+1).padStart(2,'0'),String(today.getDate()).padStart(2,'0')].join('');
drawPoster($('#sample'),{kind:'report',date:stamp,xp:285,best:952,parries:3,crits:1,url:origin + '/#play'})
  .catch(() => { $('.sample').hidden = true; });

// Leaderboard state. A late response must never replace another room or period.
let period = 'today', room = '', request, currentView = '';
const table = $('#rows'), message = $('#board-msg'), roomInput = $('#room-input');
const states = { good:'坐直中', warning:'预警中', critical:'被嘎中', truce:'休战中', sleeping:'休眠中', offline:'离线' };

function entryRow(player) {
  const row = document.createElement('tr');
  const cell = text => {
    const td = document.createElement('td');
    td.textContent = text;
    row.append(td);
    return td;
  };
  cell('#' + player.rank);
  const name = cell(player.nickname);
  const meta = document.createElement('small');
  meta.textContent = 'Lv.' + player.level + ' · ' + badgeFor(player.best_streak).title;
  name.append(meta);
  const status = cell(states[player.status] || '离线');
  const dot = document.createElement('i');
  dot.className = player.status;
  status.prepend(dot);
  cell(formatTime(player.best_streak));
  cell(player.parries + ' 次');
  cell(player.xp.toLocaleString() + ' XP');
  return row;
}

async function loadBoard() {
  request?.abort();
  const run = request = new AbortController();
  const timeout = setTimeout(() => run.abort(), 9500);
  const view = room + '/' + period;
  const params = new URLSearchParams({scope:room ? 'room' : 'global',period,limit:'50'});
  if (room) params.set('room_code',room);
  if (currentView !== view) {
    currentView = view;
    table.replaceChildren();
    $('#scope-label').textContent = room ? '好友房' : '全服公开榜';
    $('#counts').textContent = '';
    $('#room-tools').hidden = !room;
    $('#room-name').textContent = room;
    $('#progress').hidden = true;
    $('#show-invite').disabled = true;
    $('#board-time').textContent = '';
    message.textContent = '大鹅正在核对成绩…';
  }
  try {
    const res = await fetch('/api/v1/leaderboard?' + params, {signal:run.signal,cache:'no-store'});
    const data = await res.json();
    if (request !== run) return;
    if (!res.ok) {
      if (room && [400,404].includes(res.status)) {
        message.textContent = '没找到这个好友房。请向朋友核对房码，再试一次。';
        $('#show-invite').disabled = true;
        $('#board-time').textContent = '请重新输入口令';
        return;
      }
      throw new Error('Leaderboard unavailable');
    }
    const count = data.player_count ?? data.entries.length;
    const online = data.online_count ?? data.entries.filter(p => p.online).length;
    $('#counts').textContent = count + ' 人 · ' + online + ' 人在线';
    if (room) {
      $('#room-name').textContent = (data.room_name || '好友房') + ' · ' + room;
      $('#show-invite').disabled = false;
      $('#progress').hidden = false;
      const finished = data.finishers ?? data.entries.filter(p => p.best_streak >= 300).length;
      $('#progress span').textContent = '5 分钟挑战 · ' + finished + ' / ' + count + ' 人达成';
      const progress = $('#progress progress');
      progress.max = Math.max(count,1);
      progress.value = finished;
      progress.setAttribute('aria-label','达到 5 分钟连击的人数');
    }
    table.replaceChildren(...data.entries.map(entryRow));
    const day = period === 'week' ? data.week_key : data.day_key;
    const tz = data.tz_offset_hours ?? 8;
    $('#board-time').textContent = day + ' · UTC' + (tz < 0 ? '' : '+') + tz + ' · 每 20 秒刷新' + (count > data.entries.length ? ' · 前 50 名' : '');
    message.textContent = count ? '' : room ? '小队集结中，去邀请第一位搭子吧！' :
      '头名还空着！在桌面版开启联机并参与全服排行，就能来占个位置。';
  } catch {
    if (request !== run) return;
    if (!table.children.length) message.textContent = '暂时连不上排行榜，请稍后重试。';
    $('#board-time').textContent = table.children.length ? '更新失败，保留上次成绩' : '暂时离线';
  } finally { clearTimeout(timeout); }
}

function changeScope(code) {
  room = code;
  roomInput.value = code;
  loadBoard();
}
$('#room-form').onsubmit = e => {
  e.preventDefault();
  const code = inviteCode(roomInput.value,origin);
  if (code) changeScope(code);
  else {
    notify('请粘贴本站邀请链接，或输入好友房口令');
    roomInput.focus();
  }
};
$('#leave-board').onclick = () => changeScope('');
$('#show-invite').onclick = () => { if (room) showCard(roomCard(room,origin)); };
all('[data-period]').forEach(tab => tab.onclick = () => {
  period = tab.dataset.period;
  all('[data-period]').forEach(t => t.setAttribute('aria-pressed',String(t === tab)));
  loadBoard();
});
$('#refresh').onclick = loadBoard;
loadBoard();
setInterval(() => {
  if (!document.hidden && !dialog.open) loadBoard();
}, 20000);
document.addEventListener('visibilitychange', () => {
  if (!document.hidden && !dialog.open) loadBoard();
});

function handleLink() {
  const hash = location.hash;
  pendingInvite = null;
  const demo = hash.match(/^#preview(?:=(full|corner))?$/);
  if (demo) { desktopPreview(demo[1]); return; }
  if (hash === '#play') { startScreen(); return; }
  if (hash === '#poster') { showCard(site); return; }
  if (hash === '#stickers') {
    display($('#stickers-template').innerHTML);
    $('#copy-stickers').onclick = () => copy('你的工位搭子来啦！送你 6 张大鹅表情包。\n' + origin + '/#stickers');
    $('#sticker-play').onclick = () => { location.hash = 'play'; };
    return;
  }
  if (hash === '#download') { downloads(); return; }
  const card = readLink(hash,origin);
  if (card?.kind === 'duel') startScreen(card);
  else if (card) showCard(card);
  else {
    if (dialog.open) close();
    if (/^#(room|duel|report)=/.test(hash)) notify('这条分享不完整，请让朋友重新复制链接。');
  }
}
window.addEventListener('hashchange',handleLink);
handleLink();
