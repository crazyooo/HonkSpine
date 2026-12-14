import { BrowserWindow, screen } from 'electron';
import path from 'node:path';

export const origin = 'app://goose';
const windows = new Set();
const alerts = new Set();
export let dashboard;
export let pet;
let quitting = false;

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
  win.once('ready-to-show', () => win.showInactive());
  void win.loadURL(origin + '/src/renderer/' + page + '.html');
  return win;
}
export function initWindows(position, notify) {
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
  for (const win of [...alerts]) {
    alerts.delete(win);
    if (!win.isDestroyed()) win.close();
  }
}
export function showAlerts(corner, onAnyClosed) {
  closeAlerts();
  let notified = false;
  for (const display of corner
    ? [screen.getDisplayNearestPoint(screen.getCursorScreenPoint())]
    : screen.getAllDisplays()) {
    const a = display.workArea;
    const bounds = corner
      ? {
          width: 340,
          height: 260,
          x: a.x + a.width - 350,
          y: a.y + a.height - 270,
        }
      : display.bounds;
    const win = open('alert', {
      ...bounds,
      frame: false,
      skipTaskbar: true,
      alwaysOnTop: true,
      resizable: false,
      fullscreen: !corner,
    });
    win.setAlwaysOnTop(true, 'screen-saver');
    alerts.add(win);
    win.on('closed', () => {
      if (alerts.size > 0) closeAlerts();
      if (!notified && typeof onAnyClosed === 'function') {
        notified = true;
        onAnyClosed();
      }
    });
    win.once('ready-to-show', () => {
      if (display.id === screen.getPrimaryDisplay().id || corner) win.focus();
    });
  }
}
