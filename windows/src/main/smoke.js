import { app, BrowserWindow, nativeImage } from 'electron';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

// Invoked only by scripts/smoke-test.mjs. Both a command argument and the
// test runner's environment nonce are required. Never accept a profile path.
export function isolatedProfile() {
  const session = process.env.HONKSPINE_SMOKE_SESSION;
  if (!session || !/^[0-9a-f-]{36}$/.test(session) || !process.argv.includes('--honk-smoke-test'))
    return null;
  const directory = path.join(os.tmpdir(), 'HonkSpine-smoke-' + session);
  fs.mkdirSync(directory, { mode: 0o700 });
  app.setPath('userData', directory);
  app.setPath('sessionData', directory);
  return directory;
}

async function checkInvitation() {
  const byId = (id) => document.getElementById(id);
  if (!window.goose?.state) throw Error('Dashboard preload unavailable');
  const state = await window.goose.state();
  if (state.settings.online || state.settings.share || state.camera)
    throw Error('A new player must start offline and camera-free');
  for (let i = 0; i < 150 && (!byId('friends').open || byId('join').disabled); i++)
    await new Promise((resolve) => setTimeout(resolve, 50));
  if (!byId('friends').open || !byId('roomCode').value.endsWith('#room=GOOSE-WIN2') ||
      byId('join').disabled || byId('join').textContent !== '开启联机并加入' ||
      byId('online').checked || byId('share').checked ||
      byId('video').srcObject || state.room)
    throw Error('Invitation must prefill without activating camera or syncing');
}

async function checkReport() {
  const byId = (id) => document.getElementById(id);
  byId('report').click();
  for (let i = 0; i < 150 && byId('poster').hidden; i++)
    await new Promise((resolve) => setTimeout(resolve, 50));
  if (!byId('shareSheet').open || byId('poster').hidden || byId('copyImage').disabled)
    throw Error('Cannot render local report: ' + byId('posterWaiting').textContent);
  return byId('poster').toDataURL('image/png');
}

async function checkMascot() {
  for (let i = 0; i < 150 && !document.querySelector('#pupils'); i++)
    await new Promise((resolve) => setTimeout(resolve, 50));
  if (!window.goose?.state || !document.querySelector('#pupils'))
    throw Error('Desktop pet or local SVG missing');
}

async function checkPreview() {
  let s;
  for (let i = 0; i < 100; i++) {
    s = await window.goose.state();
    if (!document.body.hidden && s.reminder?.previewReady) break;
    await new Promise((resolve) => setTimeout(resolve, 30));
  }
  if (document.body.hidden || !s.reminder?.preview || !s.reminder.previewReady || !document.getElementById('actions').hidden ||
      document.body.classList.contains('vivid') !== s.settings.vividReminders ||
      document.querySelector('h1').textContent !== (s.settings.vividReminders ? '坐直啦！' : '轻轻坐直') ||
      document.querySelector('main').getBoundingClientRect().bottom > window.innerHeight)
    throw Error('Preview missing, showing real actions, or clipped');
  for (const action of ['truce', 'bribe', 'calibrate'])
    await window.goose.action(action);
  const after = await window.goose.state();
  if (after.balance !== s.balance || after.settings.pauseUntil || after.camera || !after.reminder?.preview)
    throw Error('Preview triggered a real action');
}

async function checkCompletedPreview() {
  const charge = document.getElementById('charge');
  for (let i = 0; i < 150 && charge.value < 2; i++)
    await new Promise((resolve) => setTimeout(resolve, 50));
  if (charge.value !== 2 || document.getElementById('cue').textContent !== '稳住了！' ||
      !document.querySelector('#mascot #smile')?.getClientRects().length)
    throw Error('Preview closed before the full two-second hold or smile');
}

async function checkReminder() {
  for (let i = 0; i < 100 && document.body.hidden; i++)
    await new Promise((resolve) => setTimeout(resolve, 30));
  const state = await window.goose.state();
  const byId = (id) => document.getElementById(id);
  const pending = !!state.reminder?.confirming;
  const active = state.settings.vividReminders && (state.holdingUpright || state.recovery > 0);
  for (let i = 0; i < 100 && (!byId('smile') || byId('bribe').hidden === pending ||
       document.body.classList.contains('holding') !== active || byId('charge').value !== state.recovery); i++)
    await new Promise((resolve) => setTimeout(resolve, 20));
  await document.fonts.ready;
  if (document.body.hidden || !state.reminder || state.reminder.preview ||
      byId('actions').hidden || byId('bribe').hidden === pending ||
      byId('request').disabled !== (state.balance < 10) ||
      document.body.classList.contains('holding') !== active ||
      byId('charge').value !== state.recovery || !byId('cue').innerText)
    throw Error('Reminder balance, controls or progress incorrect');
  if (!byId('smile') || !byId('eyes') || !!byId('smile').getClientRects().length !== active ||
      !!byId('eyes').getClientRects().length === active)
    throw Error('Expected the local goose to change expression with posture');
  for (const el of document.querySelectorAll('main, button, #charge, #notice, #message, #cue, #caption')) {
    if (!el.getClientRects().length) continue;
    const box = el.getBoundingClientRect();
    if (box.left < 0 || box.right > window.innerWidth || box.top < 0 || box.bottom > window.innerHeight)
      throw Error('Clipped reminder: ' + (el.id || el.tagName) + ' ' + JSON.stringify(box));
  }
  return byId('cue').textContent;
}

export async function runSmoke(directory, dashboard, pet, isolated) {
  const snap = async (win, name) => {
    if (process.env.HONKSPINE_SMOKE_SCREENSHOTS !== '1') return;
    await new Promise((resolve) => setTimeout(resolve, 240));
    const shot = await win.webContents.capturePage(undefined, { stayHidden: true });
    fs.writeFileSync(path.join(directory, name + '.png'), shot.toPNG());
  };
  const result = path.join(directory, 'result.json');
  try {
    // Only bundled test code is executed here. No renderer values or incoming
    // URLs are interpolated into the script source.
    const run = (win, test) => win.webContents.executeJavaScript('(' + test.toString() + ')()');
    await run(dashboard, checkInvitation);
    await snap(dashboard, 'invite');
    await dashboard.webContents.executeJavaScript("document.getElementById('friendsClose').click()");
    await snap(dashboard, 'dashboard');
    if (isolated.tray.isDestroyed()) throw Error('Tray unavailable');
    isolated.enterAwaySleep();
    await run(dashboard, async () => {
      const close = document.getElementById('eyes');
      for (let i = 0; i < 60 && close.hidden; i++)
        await new Promise((resolve) => setTimeout(resolve, 25));
      const before = await window.goose.state();
      if (before.camera || before.phase !== 'sleep' || close.hidden || close.textContent !== '关闭摄像头')
        throw Error('Missing close button while asleep');
      close.click();
      const after = await window.goose.state();
      if (after.settings.eyes || after.camera || after.phase !== 'closed' || document.querySelector('video').srcObject)
        throw Error('Closing a sleeping camera must never restart capture');
    });
    if (JSON.parse(fs.readFileSync(path.join(directory, 'settings.json'), 'utf8')).eyes !== false)
      throw Error('Camera off preference missing');
    for (const page of ['desk', 'ranking', 'settings', 'today']) {
      const valid = await dashboard.webContents.executeJavaScript(`
        document.querySelector('[data-tab="${page}"]').click();
        !document.getElementById('${page}').hidden &&
          document.querySelectorAll('.page:not([hidden])').length === 1 &&
          document.documentElement.scrollWidth <= window.innerWidth`);
      if (!valid) throw Error('Invalid navigation or horizontal overflow: ' + page);
      await snap(dashboard, page);
    }
    for (const [mode, vivid] of [['corner', false], ['full', false], ['corner', true], ['full', true]]) {
      const chosen = await dashboard.webContents.executeJavaScript("document.getElementById('vividReminders').checked");
      if (chosen !== vivid) await dashboard.webContents.executeJavaScript("document.getElementById('vividReminders').click()");
      await dashboard.webContents.executeJavaScript(`window.goose.action('corner', ${mode === 'corner'})`);
      if (JSON.parse(fs.readFileSync(path.join(directory, 'settings.json'), 'utf8')).vividReminders !== vivid)
        throw Error('Visual mode did not persist independently of alert location');
      await dashboard.webContents.executeJavaScript("window.goose.action('preview')");
      const alert = BrowserWindow.getAllWindows().find((w) => w !== dashboard && w !== pet && !w.isDestroyed());
      if (!alert) throw Error('Preview did not open');
      await run(alert, checkPreview);
      await snap(alert, (vivid ? '' : 'gentle-') + mode);
      if (mode === 'corner' && vivid) {
        await run(alert, checkCompletedPreview);
      } else if (mode === 'corner') {
        await alert.webContents.executeJavaScript("document.querySelector('.close').click()");
      } else {
        await alert.webContents.executeJavaScript("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))");
      }
      for (let i = 0; i < 50 && !alert.isDestroyed(); i++)
        await new Promise((resolve) => setTimeout(resolve, 40));
      if (!alert.isDestroyed()) throw Error('Could not close ' + mode + ' preview');
    }
    const png = await run(dashboard, checkReport);
    const image = nativeImage.createFromDataURL(png);
    const { width, height } = image.getSize();
    if (width !== 1080 || height !== 1440 || image.toPNG().byteLength < 15000)
      throw Error('The poster must be a full-size PNG');
    await snap(dashboard, 'share');
    await run(pet, checkMascot);
    await snap(pet, 'pet');
    const original = dashboard.getSize();
    dashboard.setSize(700, 540);
    await dashboard.webContents.executeJavaScript("document.getElementById('shareSheet').close()");
    for (const page of ['desk', 'ranking', 'settings', 'today']) {
      const fits = await dashboard.webContents.executeJavaScript(
        'document.querySelector("[data-tab=' + page + ']").click(); document.documentElement.scrollWidth <= innerWidth');
      if (!fits) throw Error('Narrow window overflow on ' + page);
    }
    await snap(dashboard, 'compact');
    dashboard.setSize(...original);

    // Real (non-preview) windows, no camera and no real score data. Exercise
    // the same preload, confirmation and persistence paths as the installer.
    const { reminders, stats, machine, broadcast, subtitle } = isolated;
    machine.recovery = 0;
    subtitle('抬头，让脖子歇一会儿。'.repeat(10));
    const cases = [
      ['高低肩', '两肩放平！'], ['缩脖', '放松肩膀！'], ['歪头', '头摆正！'],
      ['塌腰', '坐直啦！'], ['乌龟颈', '收下巴！'],
    ];
    for (const [index, [reason, cue]] of cases.entries()) {
      if (index === 1) stats.addXP(20, new Date());
      if (index === 3) subtitle('肩膀轻轻放松。');
      reminders.show(index !== 3, reason);
      broadcast();
      const alert = BrowserWindow.getAllWindows().find((w) => w !== dashboard && w !== pet && !w.isDestroyed());
      if (!alert || await run(alert, checkReminder) !== cue) throw Error('Incorrect cue: ' + reason);
      await alert.webContents.executeJavaScript("window.goose.action('bribe')");
      if (stats.balance !== (index ? 20 : 0)) throw Error('Charged without explicit confirmation');
      if (index === 0) await snap(alert, 'insufficient');
      if (index === 3) {
        await snap(alert, 'reminder');
        machine.goodSince = 1;
        broadcast();
        if (await run(alert, checkReminder) !== '保持住！') throw Error('No immediate hold feedback');
        machine.recovery = 1.2;
        broadcast();
        await run(alert, checkReminder);
        await snap(alert, 'holding');
        machine.goodSince = null;
        machine.recovery = 0;
        broadcast();
        if (await run(alert, checkReminder) !== cue) throw Error('Interrupted hold did not reset');
      }
      if (index === 4) {
        await snap(alert, 'reminder-corner');
        await alert.webContents.executeJavaScript("window.goose.action('confirmBreak')");
        await run(alert, checkReminder);
        await snap(alert, 'confirm');
        await alert.webContents.executeJavaScript("window.goose.action('cancelBreak')");
        await run(alert, checkReminder);
        if (stats.balance !== 20) throw Error('Charged after cancelling');
        await alert.webContents.executeJavaScript("window.goose.action('confirmBreak')");
        await run(alert, checkReminder);
        await alert.webContents.executeJavaScript("document.getElementById('bribe').click()");
      } else {
        await alert.webContents.executeJavaScript("document.querySelector('#actions button').click()");
      }
      for (let i = 0; i < 100 && !alert.isDestroyed(); i++)
        await new Promise((resolve) => setTimeout(resolve, 30));
      if (!alert.isDestroyed() || reminders.current) throw Error('Active reminder after dismissal');
    }
    const stored = JSON.parse(fs.readFileSync(path.join(directory, 'stats.json'), 'utf8'));
    if (stats.balance !== 10 || stored.spentXP !== 10 || !(stored.bribeUntil > Date.now()))
      throw Error('Confirmed break not saved exactly once');
    isolated.tray.destroy();
    fs.writeFileSync(result, JSON.stringify({
      ok: true, dashboard: true, preload: true, offlineInvite: true, poster: [width, height], pet: true,
      navigation: true, isolatedPreview: true, fiveCues: true, confirmedBreak: true,
      vividModes: true, instantRecovery: true, fullPreview: true, expressiveGoose: true,
      tray: true, sleepCameraOff: true,
    }));
    app.exit(0);
  } catch (error) {
    fs.writeFileSync(result, JSON.stringify({ ok: false, error: error.message }));
    app.exit(1);
  }
}
