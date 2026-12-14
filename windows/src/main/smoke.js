import { app, nativeImage } from 'electron';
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

export async function runSmoke(directory, dashboard, pet) {
  const snap = async (win, name) => {
    if (process.env.HONKSPINE_SMOKE_SCREENSHOTS !== '1') return;
    await win.webContents.executeJavaScript('new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => resolve(true))))');
    const shot = await win.webContents.capturePage();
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
    const png = await run(dashboard, checkReport);
    const image = nativeImage.createFromDataURL(png);
    const { width, height } = image.getSize();
    if (width !== 1080 || height !== 1440 || image.toPNG().byteLength < 15000)
      throw Error('The poster must be a full-size PNG');
    await snap(dashboard, 'share');
    await run(pet, checkMascot);
    await snap(pet, 'pet');
    fs.writeFileSync(result, JSON.stringify({
      ok: true, dashboard: true, preload: true, offlineInvite: true, poster: [width, height], pet: true,
    }));
    app.exit(0);
  } catch (error) {
    fs.writeFileSync(result, JSON.stringify({ ok: false, error: error.message }));
    app.exit(1);
  }
}
