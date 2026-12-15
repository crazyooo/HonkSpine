import { renderSocial, takeInvitation } from './sharing.js';

const api = window.goose;
const $ = (id) => document.getElementById(id);
const video = $('video'),
  canvas = $('hud'),
  ctx = canvas.getContext('2d');
const names = {
  ready: '待校准',
  good: '坐姿良好',
  grace: '调整坐姿',
  warning: '大鹅预警',
  crit: '请坐直',
  away: '未检测到面部',
  sleep: '休眠',
  paused: '休战中',
  closed: '摄像头已关',
};
let cameraFailed = false;
let state,
  stream,
  detectorPromise,
  epoch = 0,
  timer,
  lastFrame = -1,
  toastTimer;
let boardRequest = 0,
  boardKey = '',
  lastSceneVersion = -1,
  lastCamera = false;
const meters = [
  ['slouch', '塌腰'],
  ['forward', '探头'],
  ['tilt', '歪头'],
  ['shoulders', '颈肩'],
];
function openTab(id) {
  for (const item of document.querySelectorAll('nav button')) {
    if (item.dataset.tab === id) item.setAttribute('aria-current', 'page');
    else item.removeAttribute('aria-current');
  }
  for (const page of document.querySelectorAll('.page')) page.hidden = page.id !== id;
  if (id === 'ranking' && state) void refreshBoard();
  window.scrollTo(0, 0);
}
for (const item of document.querySelectorAll('nav button'))
  item.onclick = () => openTab(item.dataset.tab);
$('openScene').onclick = () => openTab('desk');
$('editNetwork').onclick = () => $('friendsOpen').click();
$('reloadBoard').onclick = () => refreshBoard();
for (const [key, label] of meters) {
  const row = document.createElement('label');
  row.className = 'meter';
  row.textContent = label;
  const bar = document.createElement('progress');
  bar.id = 'meter-' + key;
  bar.max = 1.5;
  bar.value = 0;
  row.append(bar);
  $('meters').append(row);
}
function toast(message) {
  clearTimeout(toastTimer);
  $('toast').textContent = message;
  toastTimer = setTimeout(() => ($('toast').textContent = ''), 4000);
}
async function invoke(name, value) {
  try {
    return await api.action(name, value);
  } catch (e) {
    toast(e.message.replace(/^Error invoking remote method.*?Error: /, ''));
    return undefined;
  }
}
function line(a, b, color, width = 2) {
  ctx.beginPath();
  ctx.strokeStyle = color;
  ctx.lineWidth = width;
  ctx.moveTo(a.x * 640, a.y * 480);
  ctx.lineTo(b.x * 640, b.y * 480);
  ctx.stroke();
}
function dot(p, color, size = 3) {
  ctx.fillStyle = color;
  ctx.beginPath();
  ctx.arc(p.x * 640, p.y * 480, size, 0, 2 * Math.PI);
  ctx.fill();
}
const mid = (a, b) => ({ x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 });
const angle = (y, x) => (Math.atan2(y, x) * 180) / Math.PI;
function sample(face, pose, matrix, draw) {
  if (draw) ctx.clearRect(0, 0, 640, 480);
  if (!face) return null;
  const leftEye = face[468] ?? mid(face[33], face[133]);
  const rightEye = face[473] ?? mid(face[263], face[362]);
  const eyes = mid(leftEye, rightEye),
    chin = face[152],
    forehead = face[10];
  const f = {
    eyeY: eyes.y,
    faceHeight: Math.hypot(
      ((chin.x - forehead.x) * 4) / 3,
      chin.y - forehead.y
    ),
    ipd: Math.hypot(((rightEye.x - leftEye.x) * 4) / 3, rightEye.y - leftEye.y),
    roll: matrix
      ? angle(matrix[1], matrix[0])
      : angle(rightEye.y - leftEye.y, ((rightEye.x - leftEye.x) * 4) / 3),
    yaw: matrix ? angle(-matrix[2], Math.hypot(matrix[0], matrix[1])) : 0,
    neckGap: null,
    shoulderTilt: null,
  };
  const shoulders = [pose?.[11], pose?.[12]];
  if (shoulders.every((p) => p && (p.visibility ?? 1) > 0.55)) {
    const [a, b] = shoulders,
      neck = mid(a, b);
    f.neckGap = (neck.y - chin.y) / Math.max(0.01, f.faceHeight);
    f.shoulderTilt = angle(
      (a.y - b.y) * Math.sign(a.x - b.x),
      (Math.abs(a.x - b.x) * 4) / 3
    );
    if (draw) {
      ctx.shadowColor = '#2ee58d';
      ctx.shadowBlur = 9;
      line(a, b, '#2ee58d', 4);
      line(neck, chin, '#79edc4', 3);
      for (const p of [a, b, neck, chin]) dot(p, '#afffd9', 5);
      ctx.shadowBlur = 0;
    }
  }
  if (draw) {
    for (const i of [33, 133, 263, 362, 1, 10, 152, 234, 454, 61, 291])
      dot(face[i], '#7fe7dc');
    const view = state.ref;
    if (view)
      for (const [y, color] of [
        [view.upright.eyeY, '#2ee58d'],
        [view.upright.eyeY + view.drop, '#f85151'],
      ])
        line({ x: 0, y }, { x: 1, y }, color);
  }
  return f;
}
async function detectors() {
  const { FilesetResolver, FaceLandmarker, PoseLandmarker } =
    await import('../../assets/vision_bundle.mjs');
  const assets = new URL('../../assets/', import.meta.url);
  const files = await FilesetResolver.forVisionTasks(
    new URL('wasm', assets).href
  );
  const options = (model) => ({
    baseOptions: {
      modelAssetPath: new URL(model + '.task', assets).href,
      delegate: 'CPU',
    },
    runningMode: 'VIDEO',
  });
  const face = await FaceLandmarker.createFromOptions(files, {
    ...options('face_landmarker'),
    numFaces: 1,
    outputFacialTransformationMatrixes: true,
  });
  try {
    const pose = await PoseLandmarker.createFromOptions(files, {
      ...options('pose_landmarker_lite'),
      numPoses: 1,
    });
    return { face, pose };
  } catch (e) {
    face.close();
    throw e;
  }
}
function stop() {
  epoch++;
  clearTimeout(timer);
  if (stream) for (const track of stream.getTracks()) track.stop();
  stream = null;
  video.srcObject = null;
  lastFrame = -1;
  ctx.clearRect(0, 0, 640, 480);
}
async function start() {
  stop();
  cameraFailed = false;
  const current = epoch;
  $('cameraMsg').textContent = '准备本地视觉模型…';
  try {
    detectorPromise ??= detectors().catch((e) => {
      detectorPromise = null;
      throw e;
    });
    const { face, pose } = await detectorPromise;
    if (current !== epoch) return;
    const media = await navigator.mediaDevices.getUserMedia({
      video: { width: 640, height: 480 },
      audio: false,
    });
    if (current !== epoch) {
      media.getTracks().forEach((t) => t.stop());
      return;
    }
    stream = media;
    video.srcObject = media;
    await video.play();
    if (current !== epoch) return;
    let staleSince = 0;
    const tick = () => {
      if (current !== epoch) return;
      try {
        if (video.readyState >= 2 && lastFrame !== video.currentTime) {
          lastFrame = video.currentTime;
          staleSince = 0;
          const t = performance.now(),
            f = face.detectForVideo(video, t),
            p = pose.detectForVideo(video, t);
          const obs = sample(
            f.faceLandmarks?.[0],
            p.landmarks?.[0],
            f.facialTransformationMatrixes?.[0]?.data,
            state.visible
          );
          api.sample(obs);
          $('cameraMsg').textContent = obs ? '' : '请将面部移入画面';
        } else {
          const now = performance.now();
          if (!staleSince) staleSince = now;
          if (now - staleSince >= 2000)
            $('cameraMsg').textContent = '摄像头画面暂停，等待新帧…';
        }
        const delay =
          state.visible || state.collected || state.exercise
            ? 200
            : ['crit', 'warning'].includes(state.phase)
              ? 500
              : state.phase === 'away'
                ? 5000
                : 1000;
        timer = setTimeout(tick, delay);
      } catch (e) {
        fail(e);
      }
    };
    tick();
  } catch (e) {
    if (current === epoch) fail(e);
  }
}
function fail(e) {
  stop();
  cameraFailed = true;
  api.sample(null);
  $('cameraMsg').textContent =
    e.name === 'NotAllowedError'
      ? '摄像头权限未开启，请在 Windows 设置中允许桌面应用访问。'
      : e.name === 'NotFoundError'
        ? '找不到摄像头，请连接后重试。'
        : '本地视觉启动失败，请检查模型资源和摄像头后重试。';
  render(state);
}
function boardRows(rows) {
  const list = $('rank');
  list.replaceChildren();
  for (const [i, row] of rows.slice(0, 100).entries()) {
    const li = document.createElement('li'),
      score = document.createElement('span');
    const self = row.self || (row.user_uuid && row.user_uuid === state.self);
    li.classList.toggle('me', !!self);
    const player = document.createElement('b');
    player.textContent = String(row.nickname || '工位小鹅') + (self ? ' · 我' : '');
    li.append(player);
    score.textContent =
      String(
        row.xp ??
          row.score ??
          ($('board').value === 'weekly'
            ? (row.week_xp ?? row.weekly_xp)
            : row.today_xp) ??
          0
      ) + ' XP';
    if (!self && row.user_uuid) {
      const button = document.createElement('button');
      button.textContent = '嘎';
      button.title = '嘎 ' + row.nickname + ' 一下';
      button.setAttribute('aria-label', button.title);
      button.onclick = async () => {
        try {
          await api.action('poke', row.user_uuid);
          toast('已向好友嘎了一声');
        } catch (e) {
          toast(e.message);
        }
      };
      score.append(button);
    }
    li.value = row.rank ?? i + 1;
    li.append(score);
    if ($('board').value === 'room' && Number.isFinite(row.best_streak)) {
      const best = Math.max(0, Math.floor(row.best_streak));
      const status = document.createElement('small');
      status.className = best >= 300 ? 'complete' : '';
      status.textContent = (row.online ? '在线' : '离线') + ' · 最长 ' + clock(best) +
        (best >= 300 ? ' · 已达标 ✓' : ' · 还差 ' + clock(300 - best));
      li.append(status);
    }
    list.append(li);
  }
}
function boardIdentity() {
  const mode = $('board').value;
  return JSON.stringify([
    mode, state.room, state.settings.server, state.settings.online,
    state.settings.nickname, state.settings.share, mode === 'local' ? state.board : null,
  ]);
}
async function refreshBoard() {
  const identity = boardIdentity();
  const changed = boardKey !== identity;
  boardKey = identity;
  const id = ++boardRequest,
    mode = $('board').value;
  if (mode === 'local') {
    boardRows(state.board);
    $('boardMsg').textContent = '与 8 位虚拟对手比今日 XP';
    return;
  }
  if (changed) {
    $('rank').replaceChildren();
    $('boardMsg').textContent = '正在获取最新成绩…';
  }
  if (!state.settings.online) {
    $('boardMsg').textContent = '启用联机后可查看排行榜。';
    return;
  }
  if (mode === 'room' && !state.room) {
    $('boardMsg').textContent = '点「联机与好友房」创建或加入房间。';
    return;
  }
  try {
    const result = await api.action('board', mode);
    if (id !== boardRequest) return;
    const rows = Array.isArray(result)
      ? result
      : (result.entries ?? result.leaderboard ?? result.players);
    if (!Array.isArray(rows)) throw Error('排行榜响应格式无法识别。');
    boardRows(rows);
    if (mode === 'room') {
      const total = result.player_count ?? rows.length;
      const done = result.finishers ?? rows.filter((r) => r.best_streak >= 300).length;
      const tz = result.tz_offset_hours;
      const zone = Number.isInteger(tz) ? ' · UTC' + (tz < 0 ? '' : '+') + tz : '';
      $('boardMsg').textContent = '今日 5 分钟挑战 · ' + done + '/' + total + ' 人达标' + zone;
    } else {
      $('boardMsg').textContent = rows.length
        ? state.settings.share ? '已参与全服排名' : '你未公开成绩，仅查看全服榜'
        : '暂无排行记录';
    }
  } catch (e) {
    if (id === boardRequest)
      $('boardMsg').textContent = '榜单未更新。' + e.message.replace(/^Error invoking remote method.*?Error: /, '');
  }
}
function clock(seconds) {
  return [Math.floor(seconds / 60), Math.floor(seconds % 60)]
    .map((n) => String(n).padStart(2, '0')).join(':');
}
function render(s) {
  state = s;
  renderSocial(s);
  if (s.camera !== lastCamera) {
    lastCamera = s.camera;
    if (s.camera) void start();
    else {
      stop();
      cameraFailed = false;
      $('cameraMsg').textContent =
        s.phase === 'closed' ? '摄像头已关闭' : '摄像头已暂停';
    }
  }
  const paused = s.phase === 'paused';
  const live = s.camera && !cameraFailed;
  const scene = s.sceneNames.find((x) => x.id === s.sceneId);
  $('status').textContent = cameraFailed ? '连接失败' : s.exercise ? '舒展中'
    : s.collected ? '采集中' : names[s.phase] || s.phase;
  $('status').classList.toggle('warn', cameraFailed || ['crit', 'warning', 'grace'].includes(s.phase));
  $('eyes').textContent = s.settings.eyes ? '关闭摄像头' : '开启摄像头';
  $('eyes').hidden = !s.settings.eyes || paused;
  $('pause').textContent = paused ? '结束休战' : '休战 30 分钟';
  $('pause').hidden = !s.camera;
  $('cameraEmpty').hidden = live;
  $('meters').hidden = !live;
  $('steps').hidden = live;
  $('cameraStart').textContent = cameraFailed ? '重试摄像头' : paused ? '结束休战' :
    s.phase === 'sleep' ? '唤醒大鹅' : '开启摄像头';
  $('cameraWelcome').textContent = cameraFailed ? '暂时没有画面' : paused
    ? '休战中 · 还剩 ' + Math.max(1, Math.ceil((s.settings.pauseUntil - Date.now()) / 60000)) + ' 分钟'
    : s.phase === 'sleep' ? '大鹅休眠中' : '大鹅准备上岗！';
  $('cameraEmpty').classList.toggle('failedCamera', cameraFailed);
  $('openScene').textContent = scene ? scene.name + '  ›' : '校准工位 →';
  $('openScene').title = scene ? '当前工位 · ' + scene.name : '开始采集坐姿';
  $('live').textContent = !live ? '等待画面' : s.exercise || s.collected ? '暂停计分'
    : !s.ref ? '尚未校准' : !s.hasFace ? '等待入镜' : '实时监测';
  $('networkStatus').textContent = !s.settings.online ? '单机模式，成绩只留在本机。'
    : s.settings.share ? '联机中，参与全服排行。' : '联机中，未公开成绩。';
  if (!s.camera) $('cameraMsg').textContent = '';
  $('hero').textContent = 'Lv. ' + s.level + ' · ' + s.settings.nickname;
  $('xp').textContent = s.balance + ' XP 可用';
  $('streak').textContent = clock(s.streak);
  $('parries').textContent = s.day.perfectParries;
  $('badge').textContent = s.badge.title;
  $('best').textContent = clock(s.badge.best);
  $('dayXP').textContent = s.day.xp + ' XP';
  $('badgeProgress').max = s.badge.target;
  $('badgeProgress').value = s.badge.best;
  $('goal').textContent = s.badge.next
    ? '连击到 ' + clock(s.badge.target) + ' 解锁「' + s.badge.next + '」'
    : '今日称号已集齐，起来活动一下吧。';
  const diff = s.day.xp - s.yesterday;
  $('compare').textContent = '比昨日此时 ' + (diff >= 0 ? '+' : '−') + Math.abs(diff);
  $('reason').textContent = s.metrics?.reasons.join(' · ') || '';
  for (const [k] of meters) {
    const ratios = s.metrics?.ratios ?? {};
    const value =
      k === 'shoulders'
        ? Math.max(ratios.neck || 0, ratios.shoulder || 0)
        : ratios[k] || 0;
    const bar = $('meter-' + k);
    bar.value = Math.max(0, value);
    bar.parentNode.classList.toggle('danger', value >= 1);
  }
  $('exerciseHelp').textContent = s.exercise || (live
    ? '跟着大鹅慢慢转头，量力而行。' : '开启摄像头后就能跟练。');
  $('exercise').disabled = !s.exercise && (!live || !s.hasFace || s.collected);
  $('exercise').textContent = s.exercise ? '结束舒展' : '开始舒展';
  $('viewName').textContent = s.editingSide ? '第二视角 · 转向另一块屏幕，让脸和双肩都入镜。'
    : s.viewCount === 2 ? '这个工位已记录两个视角。' : '让脸和双肩都入镜，按顺序完成两次采集。';
  $('calStatus').textContent = !live ? '请先开启摄像头，再开始采集。'
    : s.exercise ? '请先结束舒展，再开始采集。'
    : s.calStatus || (s.viewCount ? '当前工位已就绪，换了坐姿可以重新采集。' : '先自然坐直，再点「采集坐直」。');
  $('upright').disabled = s.collected || !live || !!s.exercise;
  $('slouch').disabled = $('upright').disabled || !s.hasUpright;
  $('side').disabled = $('upright').disabled || !s.viewCount || s.hasUpright || s.editingSide;
  $('side').textContent = s.viewCount === 2 ? '重新采集另一视角' : '＋ 添加另一视角';
  $('saveScene').disabled = s.collected || !s.viewCount || s.hasUpright || !!s.exercise;
  $('scenes').disabled = s.collected || !!s.exercise;
  $('discardScene').hidden = !s.canDiscard;
  $('discardScene').disabled = $('scenes').disabled;
  if (s.calibrationVersion !== lastSceneVersion) {
    lastSceneVersion = s.calibrationVersion;
    $('scenes').replaceChildren(
      new Option('新建工位', ''),
      ...s.sceneNames.map((x) => new Option(x.name, x.id))
    );
    $('scenes').value = s.draftId || '';
    $('sceneName').value =
      s.sceneNames.find((x) => x.id === s.draftId)?.name ||
      (s.sceneNames.length === 0 ? '我的工位' : '');
  }
  for (const id of ['sound', 'startup', 'vividReminders'])
    $(id).checked = s.settings[id];
  $('full').setAttribute('aria-pressed', String(!s.settings.corner));
  $('corner').setAttribute('aria-pressed', String(s.settings.corner));
  $('reminderHelp').textContent = (s.settings.corner ? '在屏幕角落提醒，不打断打字。' : '所有屏幕同步，Esc 跳过。')
    + (s.settings.vividReminders ? '坐直变绿，稳住 2 秒收起。' : '坐直 2 秒自动收起。');
  $('preview').disabled = !!s.reminder;
  if (boardIdentity() !== boardKey) void refreshBoard();
}
$('board').onchange = refreshBoard;
setInterval(() => {
  if (state?.visible && !$('ranking').hidden && $('board').value !== 'local') void refreshBoard();
}, 40000);
for (const id of ['upright', 'slouch', 'side', 'exercise', 'voices', 'pause'])
  $(id).onclick = () => invoke(id);
$('eyes').onclick = () => invoke('closeCamera');
$('saveScene').onclick = () => invoke('saveScene', $('sceneName').value);
$('scenes').onchange = async () => {
  await invoke('scene', $('scenes').value);
  $('scenes').value = state.draftId || '';
};
$('discardScene').onclick = () => invoke('discardScene');
for (const id of ['sound', 'startup', 'vividReminders'])
  $(id).onchange = () => invoke(id, $(id).checked);
$('corner').onclick = () => invoke('corner', true);
$('full').onclick = () => invoke('corner', false);
$('preview').onclick = () => invoke('preview');
$('cameraStart').onclick = () => {
  if (state.phase === 'paused') return invoke('pause');
  if (!state.ref && !$('today').hidden) openTab('desk');
  if (cameraFailed) {
    void start();
    render(state);
  } else void invoke('openCamera');
};
let voiceAudio, voiceUrl;
function clearVoice() {
  if (voiceAudio) {
    voiceAudio.pause();
    voiceAudio = null;
  }
  if (voiceUrl) {
    URL.revokeObjectURL(voiceUrl);
    voiceUrl = null;
  }
  speechSynthesis.cancel();
}
api.events((e) => {
  if (e.type === 'calibrate') {
    openTab('desk');
    return;
  }
  if (e.type === 'invitation') {
    void takeInvitation();
    return;
  }
  if (e.text) toast(e.text);
  if (!state?.settings.sound) return;
  const name = {
    crit: 'honk',
    poke: 'honk',
    honk: 'honk',
    parry: 'parry',
    levelup: 'levelup',
    badge: 'levelup',
  }[e.type];
  if (name)
    void new Audio('../../assets/' + name + '.wav').play().catch(() => {});
  if (e.voice) {
    clearVoice();
    if (e.voice.bytes) {
      voiceUrl = URL.createObjectURL(
        new Blob([e.voice.bytes], { type: e.voice.mime })
      );
      voiceAudio = new Audio(voiceUrl);
      voiceAudio.onended = clearVoice;
      void voiceAudio.play().catch(clearVoice);
    } else {
      const voice = new SpeechSynthesisUtterance(e.voice.text);
      voice.lang = 'zh-CN';
      const local = speechSynthesis
        .getVoices()
        .find((v) => v.localService && /^zh/i.test(v.lang));
      if (local) {
        voice.voice = local;
        speechSynthesis.speak(voice);
      }
    }
  }
});
api.observe(render);
api.state().then(render);
