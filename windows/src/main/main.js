import {
  app,
  protocol,
  session,
  safeStorage,
  net,
  Tray,
  Menu,
  screen,
  powerMonitor,
  globalShortcut,
  ipcMain,
  clipboard,
  shell,
  dialog,
} from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import * as ui from './windows.js';
import {
  OnlineClient,
  defaultServer,
  serverOrigin,
  mapOnlineStatus,
} from './onlineClient.js';
import { VoicePacks } from './voicePacks.js';
import {
  baseline,
  calibrate,
  selectView,
  evaluate,
} from '../core/calibration.js';
import { PostureStateMachine, StretchExercise } from '../core/stateMachine.js';
import { StatsStore, levelFor } from '../core/statsStore.js';
import { ScenesStore } from '../core/scenesStore.js';
import { localBoard } from '../core/leaderboard.js';
import {
  codeForServer,
  dailyBadge,
  incomingInvitation,
  roomPacket,
} from '../core/sharing.js';
import { exportImage, preparePacket } from './shareActions.js';
import { isolatedProfile, runSmoke } from './smoke.js';

protocol.registerSchemesAsPrivileged([
  {
    scheme: 'app',
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      stream: true,
      corsEnabled: true,
    },
  },
]);
const root = path.resolve(import.meta.dirname, '../..');
const smokeProfile = isolatedProfile();
const dataDir = app.getPath('userData');
function read(name, fallback) {
  try {
    return JSON.parse(fs.readFileSync(path.join(dataDir, name), 'utf8'));
  } catch (e) {
    if (e.code === 'ENOENT') return fallback;
    throw Error('无法读取 ' + name + '。请检查数据文件后重启。');
  }
}
function write(name, value) {
  const dest = path.join(dataDir, name);
  fs.writeFileSync(dest + '.tmp', JSON.stringify(value), { mode: 0o600 });
  fs.renameSync(dest + '.tmp', dest);
}
const machine = new PostureStateMachine();
let pendingInvitation = incomingInvitation(process.argv);
let openPacket = null;
let packetSerial = 0;
let settings,
  stats,
  scenes,
  accounts,
  client,
  voices,
  tray,
  drag,
  draft,
  collect,
  exercise;
let history = [],
  metrics = null,
  caption = '',
  calStatus = '',
  locked = false,
  suspended = false,
  idle = 0,
  awaySleep = false;
let seenIdle = 0,
  dirty = false,
  alertActive = false,
  calibrationVersion = 0,
  onlineError = '',
  latest = null;
function saveStats() {
  write('stats.json', stats.data);
  dirty = false;
}
function saveSettings() {
  write('settings.json', settings);
}
function onlineProfile(value) {
  return {
    server: serverOrigin(value.server),
    nickname: Array.from(String(value.nickname || '').trim()).slice(0, 20).join('') || '工位小鹅',
    share: value.share === true,
  };
}
function applyOnlineProfile(profile, enabled) {
  const next = { ...settings, ...profile, online: enabled, privacyChosen: true };
  write('settings.json', next);
  if (next.server !== settings.server) {
    stats.resetServerClock();
    client.invalidateClock();
    dirty = true;
  }
  settings = next;
  onlineError = '';
  broadcast();
}
function nowSec() {
  return performance.now() / 1000;
}
function held() {
  return settings.pauseUntil > Date.now();
}
function cameraAllowed() {
  return (
    settings.eyes &&
    !held() &&
    !locked &&
    !suspended &&
    idle < 600 &&
    !awaySleep
  );
}
function phase() {
  if (held()) return 'paused';
  if (!cameraAllowed()) return settings.eyes ? 'sleep' : 'closed';
  return machine.phase;
}
function snapshot(at = new Date()) {
  const day = stats.day(at);
  const board = localBoard(settings.nickname, day.xp, at);
  const account = accounts[settings.server];
  return {
    settings: { ...settings },
    phase: phase(),
    camera: cameraAllowed(),
    visible: ui.dashboard?.isVisible() ?? true,
    streak: Math.floor(stats.streak),
    recovery: machine.recovery,
    metrics,
    caption,
    calStatus,
    sceneId: scenes.activeId,
    sceneNames: scenes.scenes.map(({ id, name }) => ({ id, name })),
    ref: selectView(draft.views, latest) ?? draft.views[0] ?? null,
    editingSide: draft.side,
    collected: !!collect,
    calibrationVersion,
    exercise: exercise?.label || '',
    level: levelFor(stats.data.totalXP),
    balance: stats.balance,
    day: {
      xp: day.xp,
      longestStreak: day.longestStreak,
      perfectParries: day.perfectParries,
      critiques: day.critiques,
    },
    badge: dailyBadge(day.longestStreak),
    yesterday: stats.yesterdayAt(at),
    board,
    room: account?.room_code || '',
    self: account?.user_uuid || '',
    onlineError,
  };
}
function broadcast() {
  if (settings && draft) ui.update(snapshot());
}
function dismiss() {
  alertActive = false;
  ui.closeAlerts();
}
function resetObservation() {
  machine.reset();
  history = [];
  latest = null;
  metrics = null;
  stats.breakStreak();
  exercise = null;
  if (collect) {
    collect = null;
    calStatus = '采集中断，请重新采集。';
  }
  dismiss();
}
function loadDraft() {
  draft = {
    views: structuredClone(scenes.active?.views || []),
    upright: null,
    side: false,
  };
  collect = null;
  calStatus = '';
  calibrationVersion++;
  resetObservation();
}
function effect(type, text, voice) {
  ui.send(ui.pet, 'effect', { type, text });
  ui.send(ui.dashboard, 'effect', { type, text, voice });
}
function sound(type, group) {
  let voice;
  if (settings.sound && group) voice = voices.pick(group);
  caption =
    voice?.text ||
    (type === 'crit' ? '大鹅发现你又缩成一团啦！' : '漂亮，稳住了！');
  effect(type, caption, voice);
}
function observe(frame) {
  if (!cameraAllowed()) return;
  const clock = nowSec(),
    at = new Date();
  if (
    !frame ||
    !['eyeY', 'faceHeight', 'roll', 'yaw'].every((k) =>
      Number.isFinite(frame[k])
    ) ||
    frame.faceHeight <= 0
  )
    frame = null;
  latest = frame;
  if (collect) {
    if (frame) collect.frames.push(frame);
    if (clock - collect.start >= 2 && collect.frames.length >= 5) {
      try {
        const value = baseline(collect.frames);
        if (collect.kind === 'upright') {
          draft.upright = value;
          calStatus = '标准坐姿已采集，请示范塌腰。';
        } else {
          const view = calibrate(draft.upright, value);
          draft.views[draft.side ? 1 : 0] = view;
          draft.upright = null;
          calStatus = '校准完成，填写名称后保存工位。';
        }
      } catch (e) {
        calStatus = e.message;
      }
      collect = null;
    } else if (clock - collect.start >= 10) {
      collect = null;
      calStatus = '未能稳定识别面部，请重试。';
    }
  }
  if (exercise) {
    const res = frame
      ? exercise.update(frame.yaw, clock)
      : clock - exercise.start > 60
        ? { status: 'timeout' }
        : { status: 'active' };
    if (res.status === 'timeout') exercise = null;
    else if (res.status === 'complete') {
      const award = stats.claimStretchReward(at);
      saveStats();
      exercise = null;
      effect(
        'praise',
        award ? '15 秒颈椎操完成，获得 100 XP！' : '颈椎操完成，30 分钟奖励冷却中'
      );
    }
  }
  if (frame) {
    history.push(frame.ipd);
    history = history.slice(-5);
  } else history = [];
  const view = selectView(draft.views, frame);
  metrics = evaluate(view, frame, history);
  const result = machine.step(clock, metrics, {
    present: !!frame,
    calibrated: !!view,
    idle,
  });
  if (result.reset) stats.breakStreak();
  if (machine.phase === 'sleep') {
    awaySleep = true;
    seenIdle = idle;
    resetObservation();
  }
  if (machine.phase === 'good') {
    const before = levelFor(stats.data.totalXP);
    const badge = dailyBadge(stats.day(at).longestStreak);
    stats.record(result.goodSeconds, at);
    dirty ||= result.goodSeconds > 0;
    if (badge.next && stats.day(at).longestStreak >= badge.target) {
      effect('badge', '今日解锁「' + badge.next + '」！去晒战报吧。');
    } else if (levelFor(stats.data.totalXP) > before) effect('levelup', '升级啦！');
  } else if (!['grace', 'warning'].includes(machine.phase)) {
    stats.breakStreak();
  }
  if (result.event) {
    stats.event(result.event, at);
    dirty = true;
    if (result.event === 'crit' && (stats.data.bribeUntil || 0) <= Date.now()) {
      alertActive = true;
      ui.showAlerts(settings.corner, () => {
        alertActive = false;
        broadcast();
      });
      try {
        sound('crit', 'crit');
      } catch {}
    }
    if (result.event === 'perfectParry') {
      try {
        sound('parry', 'praise');
      } catch {}
    }
  }
  if (alertActive && !['warning', 'crit', 'grace'].includes(machine.phase))
    dismiss();
  broadcast();
}
function toggleEyes() {
  if (awaySleep) {
    awaySleep = false;
    settings.eyes = true;
  } else settings.eyes = !settings.eyes;
  resetObservation();
  saveSettings();
  broadcast();
}
function pause() {
  settings.pauseUntil = held() ? 0 : Date.now() + 1800000;
  resetObservation();
  saveSettings();
  broadcast();
}
function menu() {
  return Menu.buildFromTemplate([
    { label: '打开指挥台', click: ui.showDashboard },
    { label: cameraAllowed() ? '大鹅闭眼' : '开启摄像头', click: toggleEyes },
    { label: held() ? '结束休战' : '休战 30 分钟', click: pause },
    { type: 'separator' },
    { label: '退出 HonkSpine', click: () => app.quit() },
  ]);
}
async function heartbeat() {
  if (!settings.online) return;
  try {
    await client.heartbeat();
    onlineError = '';
  } catch (e) {
    onlineError = e.message;
  }
  broadcast();
}
function onlineStats() {
  const at = new Date();
  return {
    ...stats.onlineDay(at),
    level: levelFor(stats.data.totalXP),
    total_xp: Math.floor(stats.balance),
    streak_seconds: Math.floor(stats.streak),
    status: mapOnlineStatus(phase()),
  };
}
async function action(sender, name, value) {
  if (sender === ui.pet.webContents) {
    const point = screen.getCursorScreenPoint();
    if (name === 'toggle') ui.toggleDashboard();
    else if (name === 'menu') menu().popup({ window: ui.pet });
    else if (name === 'honk') effect('honk', 'HONK!');
    else if (name === 'dragStart') drag = { point, pos: ui.pet.getPosition() };
    else if (name === 'drag' && drag)
      ui.pet.setPosition(
        drag.pos[0] + point.x - drag.point.x,
        drag.pos[1] + point.y - drag.point.y
      );
    else if (name === 'dragEnd' && drag) {
      const [x, y] = ui.pet.getPosition();
      if (x !== drag.pos[0] || y !== drag.pos[1]) {
        settings.petPosition = { x, y };
        saveSettings();
      }
      drag = null;
    }
    return;
  }
  if (ui.isAlert(sender)) {
    if (!alertActive) return;
    if (name === 'straight') return '请保持标准坐姿 2 秒，大鹅会自动解除警报。';
    if (name === 'bribe') {
      if (!stats.spendXP(10)) return '可用 XP 不足 10。';
      stats.data.bribeUntil = Date.now() + 300000;
      saveStats();
    } else if (name === 'truce') {
      pause();
      return;
    } else if (name !== 'dismiss') return;
    dismiss();
    broadcast();
    return;
  }
  if (sender !== ui.dashboard.webContents) throw Error('窗口无权操作。');
  switch (name) {
    case 'eyes':
      toggleEyes();
      break;
    case 'pause':
      pause();
      break;
    case 'scene':
      scenes.select(value);
      write('scenes.json', scenes);
      loadDraft();
      break;
    case 'side':
      if (!draft.views[0]) throw Error('请先完成第一组校准。');
      draft.side = true;
      draft.upright = null;
      calStatus = '切换到另一视角，再依次采集标准和塌腰坐姿。';
      break;
    case 'upright':
    case 'slouch':
      if (!cameraAllowed()) throw Error('请先开启摄像头并结束休战。');
      if (name === 'slouch' && !draft.upright)
        throw Error('请先采集标准坐姿。');
      collect = { kind: name, frames: [], start: nowSec() };
      calStatus = '采集中，请保持姿势约 2 秒。';
      break;
    case 'saveScene':
      if (collect || draft.upright) throw Error('请完成两步采集后再保存。');
      scenes.save({ id: scenes.activeId, name: value, views: draft.views });
      write('scenes.json', scenes);
      loadDraft();
      calStatus = '工位已保存。';
      break;
    case 'exercise':
      if (!latest || !cameraAllowed()) throw Error('请面向摄像头后再开始。');
      exercise = new StretchExercise(latest.yaw, nowSec());
      break;
    case 'voices':
      await shell.openPath(voices.directory);
      break;
    case 'corner':
    case 'sound':
    case 'startup':
      settings[name] = value === true;
      if (name === 'startup')
        app.setLoginItemSettings({
          openAtLogin: settings.startup,
          path: process.env.PORTABLE_EXECUTABLE_FILE || process.execPath,
        });
      saveSettings();
      break;
    case 'onlineSettings': {
      applyOnlineProfile(onlineProfile(value), value.online === true);
      await heartbeat();
      return { ...settings, onlineError };
    }
    case 'takeInvitation': {
      const invite = pendingInvitation;
      pendingInvitation = null;
      return invite;
    }
    case 'checkInvitation':
      try {
        return { code: codeForServer(value, settings.server) };
      } catch (error) {
        return { error: error.message };
      }
    case 'board':
      return client.board(value);
    case 'enableAndJoin':
    case 'enableAndCreate':
    case 'create':
    case 'join':
    case 'leave': {
      const firstUse = name === 'enableAndJoin' || name === 'enableAndCreate';
      const command = firstUse ? (name === 'enableAndJoin' ? 'join' : 'create') : name;
      const consent = firstUse ? onlineProfile(value) : null;
      const code = await client.room(command, firstUse ? value.input : value, consent);
      if (consent) applyOnlineProfile(consent, true);
      if (command === 'create')
        clipboard.writeText(roomPacket(settings.server, code).text);
      broadcast();
      if (command !== 'leave') void heartbeat();
      return code;
    }
    case 'poke':
      await client.poke(value);
      break;
    case 'prepareShare': {
      const at = new Date();
      openPacket = { ...preparePacket(value, snapshot(at), at), id: ++packetSerial };
      return openPacket;
    }
    case 'copyText':
      if (!openPacket || openPacket.id !== value) throw Error('请重新打开分享预览。');
      clipboard.writeText(openPacket.text);
      return true;
    case 'copyInvite':
    case 'copyCode': {
      const invite = preparePacket('room', snapshot(), new Date());
      clipboard.writeText(name === 'copyCode' ? invite.code : invite.text);
      return true;
    }
    case 'copyImage':
    case 'saveImage':
      return exportImage(ui.dashboard, name, value);
    default:
      throw Error('未知操作。');
  }
  broadcast();
}
async function start() {
  fs.mkdirSync(dataDir, { recursive: true });
  idle = powerMonitor.getSystemIdleTime();
  locked = powerMonitor.getSystemIdleState(600) === 'locked';
  settings = {
    eyes: false,
    pauseUntil: 0,
    sound: true,
    corner: false,
    startup: false,
    nickname: '工位小鹅',
    online: false,
    share: false,
    server: defaultServer,
    ...read('settings.json', {}),
  };
  const encryptedAccounts = read('accounts.json', null);
  accounts = encryptedAccounts
    ? JSON.parse(safeStorage.decryptString(Buffer.from(encryptedAccounts, 'base64')))
    : {};
  // v0.3 saved share=true even for users who only toggled the camera.
  // Preserve existing online choices, but never opt new players in by default.
  if (!settings.privacyChosen && !settings.online && !Object.keys(accounts).length)
    settings.share = false;
  stats = new StatsStore(read('stats.json', {}));
  scenes = new ScenesStore(read('scenes.json', {}));
  loadDraft();
  voices = new VoicePacks(path.join(dataDir, 'VoicePacks'));
  client = new OnlineClient({
    accounts,
    save: () => {
      if (!safeStorage.isEncryptionAvailable()) throw Error('系统暂时无法安全保存联机身份。');
      const bytes = safeStorage.encryptString(JSON.stringify(accounts));
      write('accounts.json', bytes.toString('base64'));
    },
    getSettings: () => settings,
    getStats: onlineStats,
    applyServerClock: (key, offset) => {
      const corrected = stats.correctServerClock(key, offset);
      dirty ||= corrected;
      return corrected;
    },
    onHeartbeat: (result) => {
      if (result?.day_key) {
        // A break may have debited XP while the request was in flight.
        // A server acknowledgement must never refill the local score.
        stats.syncServerDay(result.day_key, 0, result.tz_offset_hours);
        dirty = true;
      }
    },
    onPokes: (pokes) => {
      for (const p of pokes)
        effect(
          'poke',
          p.message ||
            (p.from_name || p.from_nickname || '好友') + ' 嘎了你一下！'
        );
    },
  });
  const csp =
    "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; media-src 'self' blob:; connect-src 'self'; worker-src 'self' blob:; frame-src 'none'; object-src 'none'";
  protocol.handle('app', async (req) => {
    const url = new URL(req.url);
    if (
      url.hostname !== 'goose' ||
      !/^\/(src\/renderer|assets)\/[\w./-]+$/.test(url.pathname) ||
      url.pathname.includes('..')
    )
      return new Response(null, { status: 404 });
    const file = path.join(root, url.pathname.slice(1));
    const response = await net.fetch(pathToFileURL(file).href);
    const headers = new Headers(response.headers);
    headers.set('Content-Security-Policy', csp);
    if (/\.m?js$/.test(file)) headers.set('Content-Type', 'text/javascript');
    if (file.endsWith('.wasm')) headers.set('Content-Type', 'application/wasm');
    return new Response(response.body, { status: response.status, headers });
  });
  const dashURL = ui.origin + '/src/renderer/dashboard.html';
  session.defaultSession.setPermissionRequestHandler(
    (wc, permission, callback, details) => {
      callback(
        permission === 'media' &&
          wc === ui.dashboard?.webContents &&
          wc.getURL() === dashURL &&
          cameraAllowed() &&
          details.mediaTypes?.includes('video') &&
          !details.mediaTypes.includes('audio')
      );
    }
  );
  session.defaultSession.setPermissionCheckHandler(
    (wc, permission, origin, details) =>
      permission === 'media' &&
      wc === ui.dashboard?.webContents &&
      wc.getURL() === dashURL &&
      cameraAllowed() &&
      details.mediaType !== 'audio'
  );
  ipcMain.handle('state', () => snapshot());
  ipcMain.on('sample', (event, frame) => {
    if (event.sender === ui.dashboard.webContents) observe(frame);
  });
  ipcMain.handle('action', (event, name, value) =>
    action(event.sender, name, value)
  );
  ui.initWindows(settings.petPosition, broadcast);
  if (smokeProfile) {
    await runSmoke(smokeProfile, ui.dashboard, ui.pet);
    return;
  }
  const unpackedIcon = path.join(
    root.replace(/app\.asar$/, 'app.asar.unpacked'),
    'assets',
    'icon.png'
  );
  const trayIconPath = fs.existsSync(unpackedIcon)
    ? unpackedIcon
    : path.join(root, 'assets', 'icon.png');
  tray = new Tray(trayIconPath);
  tray.setToolTip('HonkSpine · 大鹅指挥台');
  tray.on('click', ui.toggleDashboard);
  tray.on('right-click', () => tray.popUpContextMenu(menu()));
  for (const [key, fn] of [
    ['C', ui.toggleDashboard],
    ['P', pause],
    ['E', toggleEyes],
  ])
    globalShortcut.register('Control+Alt+' + key, fn);
  for (const event of ['lock-screen', 'unlock-screen', 'suspend', 'resume'])
    powerMonitor.on(event, () => {
      if (event === 'lock-screen' || event === 'unlock-screen')
        locked = event === 'lock-screen';
      else suspended = event === 'suspend';
      idle = powerMonitor.getSystemIdleTime();
      awaySleep = false;
      resetObservation();
      broadcast();
    });
  setInterval(() => {
    if (!ui.pet || ui.pet.isDestroyed()) return;
    const p = screen.getCursorScreenPoint(),
      b = ui.pet.getBounds();
    ui.send(ui.pet, 'cursor', {
      cursorX: p.x,
      cursorY: p.y,
      petCenterX: b.x + b.width / 2,
      petCenterY: b.y + b.height / 2,
    });
  }, 1000 / 30);
  setInterval(() => {
    const previous = idle;
    idle = powerMonitor.getSystemIdleTime();
    if (idle >= 600 !== previous >= 600) resetObservation();
    if (awaySleep) {
      if (idle < seenIdle) awaySleep = false;
      seenIdle = idle;
    }
    if (settings.pauseUntil && !held()) {
      settings.pauseUntil = 0;
      saveSettings();
    }
    broadcast();
  }, 1000);
  setInterval(() => {
    if (dirty) saveStats();
  }, 5000);
  setInterval(heartbeat, 40000);
  void heartbeat();
}
if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', (_event, argv) => {
    const invite = incomingInvitation(argv);
    if (invite) pendingInvitation = invite;
    if (ui.dashboard) {
      ui.showDashboard();
      if (invite) ui.send(ui.dashboard, 'effect', { type: 'invitation' });
    }
  });
  app.on('before-quit', () => {
    ui.allowQuit();
    if (dirty) saveStats();
  });
  app.on('will-quit', () => globalShortcut.unregisterAll());
  app
    .whenReady()
    .then(start)
    .catch((e) => {
      if (smokeProfile) {
        fs.writeFileSync(path.join(smokeProfile, 'result.json'), JSON.stringify({ ok: false, error: e.message }));
        app.exit(1);
        return;
      }
      dialog.showErrorBox('HonkSpine 启动失败', e.message);
      app.quit();
    });
}
