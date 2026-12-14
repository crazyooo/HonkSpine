import { battleReport } from './leaderboard.js';
import { dayKey } from './statsStore.js';

export const defaultServer = 'https://goose.crazymaxcode.com';

export function serverOrigin(value) {
  const raw = String(value ?? '').trim();
  if (
    !/^https?:\/\/[^/?#\\\s@]+\/?$/i.test(raw) ||
    /[\u0000-\u001f\u007f]/.test(raw)
  ) throw Error('请输入服务器根网址，不能带路径、查询参数或账号信息。');
  let url;
  try {
    url = new URL(raw);
  } catch {
    throw Error('请输入完整的服务器网址。');
  }
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  if (url.protocol !== 'https:' && !(local && url.protocol === 'http:'))
    throw Error('服务器需要 HTTPS 地址，本机开发也可使用 HTTP。');
  return url.origin;
}

// Older self-hosted servers accept custom codes. Keep those usable as well.
export function roomCode(value) {
  if (typeof value !== 'string' || !/^[A-Za-z0-9-]{4,20}$/.test(value))
    throw Error('口令应为 4 至 20 位字母、数字或短横线。');
  return value.toUpperCase();
}

function parseLink(raw) {
  const deep = raw.match(/^honkspine:\/\/join\/([a-z0-9-]{4,20})\?server=([^&?#\s]+)$/i);
  if (deep)
    return { code: roomCode(deep[1]), server: serverOrigin(decodeURIComponent(deep[2])) };
  const web = raw.match(/^(https?:\/\/[^/?#\s]+)\/?#room=([a-z0-9-]{4,20})$/i);
  if (web) return { code: roomCode(web[2]), server: serverOrigin(web[1]) };
  throw Error('请粘贴完整的好友房邀请或房间口令。');
}

// A malformed/cross-server link must never be silently reinterpreted as a
// plain code. Reject competing URLs and contradictory codes in pasted text.
export function parseInvitation(value) {
  const text = typeof value === 'string' ? value.trim() : '';
  if (!text || text.length > 2048) throw Error('请粘贴好友房邀请或口令。');
  if (/^[A-Za-z0-9-]{4,20}$/.test(text))
    return { code: roomCode(text), server: null };
  const parts = text.split(/[\s，。？！、【】「」（）“”：<>"'()]+/u);
  const links = parts.filter((part) => part.includes('://'));
  if (links.length !== 1) throw Error('一次只能打开一条完整的好友房邀请。');
  let invite;
  try {
    invite = parseLink(links[0]);
  } catch {
    throw Error('邀请链接格式不对，请重新复制完整链接。');
  }
  const printed = parts.filter((p) => /^goose-[a-z0-9]{4}$/i.test(p));
  if (printed.some((c) => c.toUpperCase() !== invite.code))
    throw Error('文字口令和链接不一致，请让朋友重新发一条邀请。');
  return invite;
}

export function codeForServer(value, origin) {
  const { server, code } = parseInvitation(value);
  if (server && server !== serverOrigin(origin))
    throw Error('邀请来自 ' + server + '，与当前服务器不同，未加入。');
  return code;
}

// Windows passes an untrusted protocol URL among other application arguments.
// Never execute the link or apply its server as a preference.
export function incomingInvitation(argv) {
  const args = argv.filter((arg) => typeof arg === 'string' && /^honkspine:/i.test(arg));
  if (!args.length) return null;
  if (args.length === 1 && args[0].length <= 2048) {
    try {
      const { code, server } = parseLink(args[0]);
      return { code, server, url: server + '/#room=' + code };
    } catch {}
  }
  return { error: '邀请链接不完整，请让朋友重新发一条，或直接粘贴口令。' };
}

const titles = [
  [0, '工位小鹅'],
  [60, '挺直新星'],
  [300, '墨镜巡逻员'],
  [900, '金冠队长'],
  [1800, '发光大鹅'],
];

const clamp = (n, max) =>
  Number.isFinite(n) ? Math.max(0, Math.min(max, Math.floor(n))) : 0;

export function dailyBadge(seconds) {
  const best = clamp(seconds, 86400);
  const i = titles.findLastIndex(([start]) => start <= best);
  const [start, title] = titles[i];
  const [target, next] = titles[i + 1] ?? [start, null];
  return { best, title, target, next };
}

// Build cards by explicit allow-list. Never serialize the settings, user ID,
// rank rows, invitation code or other account state into a report.
export function reportPacket(origin, at, day, rank) {
  const date = dayKey(at).replaceAll('-', '');
  const xp = clamp(day.xp, 999999);
  const { best, title } = dailyBadge(day.longestStreak);
  const parries = clamp(day.perfectParries, 99999);
  const crits = clamp(day.critiques, 99999);
  const url = serverOrigin(origin) + '/#report=' +
    [date, xp, best, parries, crits].join('.');
  const text = battleReport({
    title, rank, url,
    day: { xp, longestStreak: best, perfectParries: parries, critiques: crits },
  });
  return { kind: 'report', date, xp, best, parries, crits, url, text };
}

export function roomPacket(origin, value) {
  const code = roomCode(value);
  const url = serverOrigin(origin) + '/#room=' + code;
  const text = [
    '大鹅盯上我了，你也来！比比谁先坐直 5 分钟。',
    'HonkSpine 好友房 ' + code,
    url,
  ].join('\n');
  return { kind: 'room', code, url, text };
}
