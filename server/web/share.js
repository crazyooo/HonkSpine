// Link fragments never reach the HTTP server. They are untrusted local
// snapshots, not a source of XP or authenticated leaderboard results.
const ROOM = /^[A-Z0-9-]{4,20}$/i;

export function inviteCode(input, origin) {
  const text = input.trim();
  if (text.length > 2048) return null;
  if (ROOM.test(text)) return text.toUpperCase();
  const parts = text.split(/[\s，。？！、【】「」（）“”：<>"'()]+/u);
  const urls = parts.filter(part => part.includes('://'));
  if (urls.length !== 1) return null;
  const match = urls[0].match(/^(https?:\/\/[^/?#\s]+)\/?#room=([a-z0-9-]{4,20})$/i);
  if (!match || match[1].toLowerCase() !== origin.toLowerCase()) return null;
  const code = match[2].toUpperCase();
  if (parts.some(part => /^goose-[a-z0-9]{4}$/i.test(part) && part.toUpperCase() !== code)) return null;
  return code;
}

export function roomCard(code, origin) {
  if (!ROOM.test(code)) return null;
  code = code.toUpperCase();
  return { kind:'room', code, url:origin + '/#room=' + code };
}

export function duelCard(times, origin) {
  if (times.length !== 3 || times.some(t => !Number.isInteger(t) || t < 1 || t > 2000)) return null;
  const score = Math.round(times.reduce((total, t) => total + t, 0) / times.length);
  return { kind:'duel', score, times, url:origin + '/#duel=' + times.join('.') };
}

export function readLink(hash, origin) {
  if (hash.length > 64) return null;
  if (hash.startsWith('#room=')) return roomCard(hash.slice(6), origin);
  if (/^#duel=\d{1,4}\.\d{1,4}\.\d{1,4}$/.test(hash))
    return duelCard(hash.slice(6).split('.').map(Number), origin);
  const match = /^#report=(\d{8})\.(\d{1,6})\.(\d{1,5})\.(\d{1,5})\.(\d{1,5})$/.exec(hash);
  if (!match) return null;
  const [,date,xp,best,parries,crits] = match;
  const iso = date.slice(0,4) + '-' + date.slice(4,6) + '-' + date.slice(6);
  const day = new Date(iso + 'T00:00:00Z');
  if (Number.isNaN(day.valueOf()) || day.toISOString().slice(0,10) !== iso || +best > 86400) return null;
  return { kind:'report', date, xp:+xp, best:+best, parries:+parries, crits:+crits, url:origin + '/' + hash };
}

export function shareText(card) {
  if (card.kind === 'play')
    return '群里谁的手比鹅快？只在「坐直！」时点，三轮见分晓。手机打开就能玩，不用摄像头。\n' + card.url;
  if (card.kind === 'room')
    return '大鹅盯上我了，你也来！比比谁先坐直 5 分钟。\nHonkSpine 好友房 ' + card.code + '\n' + card.url;
  if (card.kind === 'duel')
    return '我在大鹅反应赛的三轮平均成绩是 ' + card.score + ' 毫秒。你能比我快吗？\n' + card.url;
  if (card.kind === 'report')
    return '这张大鹅战报，最长连击 ' + Math.floor(card.best / 60) + ' 分 ' + card.best % 60 + ' 秒。要不要比一局？\n' + card.url;
  return '工位上来了一只管坐姿的大鹅，一驼背它就嘎。来试试你能比它快多少？\n' + card.url;
}

export function nativeJoinURL(card) {
  if (card.kind !== 'room' || !ROOM.test(card.code)) return '';
  return 'honkspine://join/' + card.code + '?server=' + encodeURIComponent(new URL(card.url).origin);
}
