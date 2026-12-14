const rivals = [
  ['工位守门鹅', 180],
  ['晨会冠军', 145],
  ['咖啡续命师', 116],
  ['表格剑客', 92],
  ['午休巡逻员', 71],
  ['键盘骑士', 53],
  ['摸鱼观察员', 31],
  ['实习小鹅', 16],
];
export function localBoard(nickname, xp, at = new Date()) {
  const minute = at.getHours() * 60 + at.getMinutes();
  const progress = Math.min(1, Math.max(0.06, (minute - 8 * 60) / 600));
  return [
    ...rivals.map(([name, goal]) => ({
      nickname: name,
      score: Math.floor(goal * progress),
    })),
    { nickname, score: xp, self: true },
  ].sort((a, b) => b.score - a.score || Number(!!b.self) - Number(!!a.self));
}
export function battleReport({ title, day, rank, url }) {
  const best = Math.floor(day.longestStreak);
  const time = (best >= 60 ? Math.floor(best / 60) + ' 分 ' : '') + (best % 60) + ' 秒';
  return [
    'HonkSpine · 我今天是「' + (title || '工位小鹅') + '」',
    '最长连击 ' + time + '，今日 ' + day.xp + ' XP，单机第 ' + rank + ' 名。',
    '完美招架 ' + day.perfectParries + ' 次，挨嘎 ' + day.critiques + ' 次。你能超过我吗？',
    ...(url ? [url] : []),
  ].join('\n');
}
