const api = window.goose;
const $ = (id) => document.getElementById(id);
const video = $('video'),
  canvas = $('hud'),
  ctx = canvas.getContext('2d');
const names = {
  ready: '待校准',
  good: '坐姿良好',
  grace: '调整坐姿',
  warning: '炸弹预警',
  crit: '暴击提醒',
  away: '未检测到面部',
  sleep: '休眠',
  paused: '休战中',
  closed: '大鹅闭眼',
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
  $('eyes').textContent = '重试摄像头';
}
function boardRows(rows) {
  const list = $('rank');
  list.replaceChildren();
  for (const [i, row] of rows.slice(0, 100).entries()) {
    const li = document.createElement('li'),
      score = document.createElement('span');
    const self = row.self || (row.user_uuid && row.user_uuid === state.self);
    li.classList.toggle('me', !!self);
    li.textContent = String(row.nickname || '工位小鹅') + (self ? ' · 我' : '');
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
      button.textContent = '📣';
      button.title = '嘎 ' + row.nickname + ' 一下';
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
    list.append(li);
  }
}
async function refreshBoard() {
  const id = ++boardRequest,
    mode = $('board').value;
  if (mode === 'local') {
    boardRows(state.board);
    $('boardMsg').textContent = '';
    return;
  }
  $('rank').replaceChildren();
  if (!state.settings.online) {
    $('boardMsg').textContent = '启用联机后可查看排行榜。';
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
    $('boardMsg').textContent = rows.length ? '' : '暂无排行记录';
  } catch (e) {
    if (id === boardRequest) $('boardMsg').textContent = e.message;
  }
}
function render(s) {
  const initial = !state;
  state = s;
  $('status').textContent = names[s.phase] || s.phase;
  $('eyes').textContent = s.camera
    ? cameraFailed
      ? '重试摄像头'
      : '大鹅闭眼'
    : s.phase === 'sleep'
      ? '唤醒大鹅'
      : '开启摄像头';
  $('pause').textContent = s.phase === 'paused' ? '结束休战' : '休战 30 分钟';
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
  $('hero').textContent = 'Lv. ' + s.level + ' · ' + s.settings.nickname;
  $('xp').textContent = s.balance + ' XP 可用';
  $('streak').textContent = s.streak;
  $('parries').textContent = s.day.perfectParries;
  const diff = s.day.xp - s.yesterday;
  $('compare').textContent =
    '今日 ' +
    s.day.xp +
    ' XP，比昨日同时刻' +
    (diff >= 0 ? '多 ' : '少 ') +
    Math.abs(diff) +
    ' XP';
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
  $('exerciseHelp').textContent = s.exercise || '保持舒适，按提示缓慢转头。';
  $('exercise').disabled = !!s.exercise;
  $('calStatus').textContent = s.calStatus || '坐直后采集，再示范一次塌腰。';
  for (const id of ['upright', 'slouch', 'saveScene', 'side'])
    $(id).disabled = s.collected;
  if (s.calibrationVersion !== lastSceneVersion) {
    lastSceneVersion = s.calibrationVersion;
    $('scenes').replaceChildren(
      new Option('新建工位', ''),
      ...s.sceneNames.map((x) => new Option(x.name, x.id))
    );
    $('scenes').value = s.sceneId || '';
    $('sceneName').value =
      s.sceneNames.find((x) => x.id === s.sceneId)?.name || '';
  }
  for (const id of ['corner', 'sound', 'startup'])
    $(id).checked = s.settings[id];
  if (initial) {
    $('online').checked = s.settings.online;
    $('share').checked = s.settings.share;
    $('nickname').value = s.settings.nickname;
    $('server').value = s.settings.server;
  }
  $('room').textContent =
    s.onlineError || (s.room ? '当前房间 ' + s.room : '尚未加入好友房');
  const key = JSON.stringify([
    s.room,
    s.settings.server,
    s.settings.online,
    s.settings.nickname,
    $('board').value === 'local' ? s.board : null,
  ]);
  if (key !== boardKey) {
    boardKey = key;
    void refreshBoard();
  }
}
$('board').onchange = refreshBoard;
setInterval(() => {
  if (state?.visible && $('board').value !== 'local') void refreshBoard();
}, 40000);
for (const id of ['upright', 'slouch', 'side', 'exercise', 'voices', 'pause'])
  $(id).onclick = () => invoke(id);
$('eyes').onclick = () => {
  if (state.camera && cameraFailed) {
    void start();
  } else void invoke('eyes');
};
$('saveScene').onclick = () => invoke('saveScene', $('sceneName').value);
$('scenes').onchange = () => invoke('scene', $('scenes').value);
for (const id of ['corner', 'sound', 'startup'])
  $(id).onchange = () => invoke(id, $(id).checked);
$('report').onclick = async () => {
  try {
    await api.action('report');
    toast('今日战报已复制');
  } catch (e) {
    toast(e.message);
  }
};
$('connect').onclick = () =>
  invoke('onlineSettings', {
    online: $('online').checked,
    server: $('server').value,
    nickname: $('nickname').value,
    share: $('share').checked,
  });
for (const id of ['create', 'join', 'leave'])
  $(id).onclick = async () => {
    const result = await invoke(id, $('roomCode').value);
    if (result !== undefined) {
      toast(
        id === 'create'
          ? '房间口令已复制'
          : id === 'leave'
            ? '已退出房间'
            : '已加入房间'
      );
      void refreshBoard();
    }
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
  if (e.text) toast(e.text);
  if (!state?.settings.sound) return;
  const name = {
    crit: 'honk',
    poke: 'honk',
    honk: 'honk',
    parry: 'parry',
    levelup: 'levelup',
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
