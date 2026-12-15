import { BrowserWindow, screen } from 'electron';
import path from 'node:path';

export const origin = 'app://goose';
const windows = new Set();
const alerts = new Set();
let alertRound = null;
export let dashboard;
export let pet;
let quitting = false;
let smoke = false;

function open(page, options) {
  const win = new BrowserWindow({
    show: false,
    autoHideMenuBar: true,
    backgroundColor: '#080c12',
    ...options,
    webPreferences: {
      preload: path.join(import.meta.dirname, 'preload.js'),
      contextIsolation: true,
      sandbox: true,
      nodeIntegration: false,
      backgroundThrottling: false,
    },
  });
  windows.add(win);
  win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  win.webContents.on('will-navigate', (e) => e.preventDefault());
  win.on('closed', () => {
    windows.delete(win);
    alerts.delete(win);
  });
  win.once('ready-to-show', () => {
    if (!win.isDestroyed() && (page !== 'alert' || (alerts.has(win) && !smoke))) win.showInactive();
  });
  void win.loadURL(origin + '/src/renderer/' + page + '.html');
  return win;
}
export function initWindows(position, notify, isolated = false) {
  smoke = isolated;
  const area = screen.getPrimaryDisplay().workArea;
  dashboard = open('dashboard', {
    backgroundColor: '#fffaf0',
    width: Math.min(976, area.width),
    height: Math.min(780, area.height),
    minWidth: 700,
    minHeight: 540,
    title: 'HonkSpine · 大鹅指挥台',
  });
  dashboard.on('close', (e) => {
    if (!quitting) {
      e.preventDefault();
      dashboard.hide();
    }
  });
  dashboard.on('show', notify);
  dashboard.on('hide', notify);
  const visible =
    position &&
    Number.isInteger(position.x) &&
    Number.isInteger(position.y) &&
    screen
      .getAllDisplays()
      .some(
        ({ workArea: a }) =>
          position.x + 105 >= a.x &&
          position.y + 85 >= a.y &&
          position.x + 105 < a.x + a.width &&
          position.y + 85 < a.y + a.height
      );
  const pos = visible
    ? position
    : { x: area.x + area.width - 230, y: area.y + area.height - 190 };
  pet = open('pet', {
    ...pos,
    width: 210,
    height: 170,
    frame: false,
    transparent: true,
    backgroundColor: '#00000000',
    resizable: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    hasShadow: false,
  });
}
export function showDashboard() {
  if (dashboard.isMinimized()) dashboard.restore();
  dashboard.show();
  dashboard.focus();
}
export function toggleDashboard() {
  if (dashboard.isVisible()) dashboard.hide();
  else showDashboard();
}
export function allowQuit() {
  quitting = true;
}
export function send(win, channel, data) {
  if (win && !win.isDestroyed() && !win.webContents.isDestroyed())
    win.webContents.send(channel, data);
}
export function update(data) {
  for (const win of windows) send(win, 'update', data);
}
export function isAlert(sender) {
  return [...alerts].some((w) => w.webContents === sender);
}
export function closeAlerts() {
  alertRound = null;
  for (const win of [...alerts]) {
    alerts.delete(win);
    if (!win.isDestroyed()) win.close();
  }
}
export function showAlerts(corner, onAnyClosed, preview = false, onPreviewReady) {
  closeAlerts();
  const round = (alertRound = {});
  const active = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
  for (const display of corner || preview ? [active] : screen.getAllDisplays()) {
    const a = display.workArea;
    const w = Math.min(408, a.width);
    const h = Math.min(248, a.height);
    const bounds = corner
      ? {
          width: w,
          height: h,
          x: a.x + Math.max(0, a.width - w - 12),
          y: a.y + Math.max(0, a.height - h - 12),
        }
      : smoke ? { width: 920, height: 600 } : display.bounds;
    const win = open('alert', {
      ...bounds,
      frame: false,
      skipTaskbar: true,
      alwaysOnTop: true,
      resizable: false,
      transparent: true,
      hasShadow: false,
      backgroundColor: '#00000000',
    });
    win.setAlwaysOnTop(true, 'screen-saver');
    alerts.add(win);
    win.on('closed', () => {
      // A slow native "closed" from a replaced preview must not dismiss a real alert.
      if (round !== alertRound) return;
      closeAlerts();
      onAnyClosed?.();
    });
    win.once('ready-to-show', () => {
      if (round !== alertRound || win.isDestroyed()) return;
      if (preview) onPreviewReady?.();
      if (!smoke && !corner && display.id === active.id) win.focus();
    });
  }
}
