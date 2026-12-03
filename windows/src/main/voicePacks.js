import fs from 'node:fs';
import path from 'node:path';

const lines = {
  crit: [
    '脖子要伸进屏幕啦，收一收！',
    '鹅都挺直了，你呢？',
    '屏幕不会跑，肩膀放松。',
    '嘿，把下巴轻轻收回来。',
    '暂停探头，大鹅看见你啦！',
  ],
  praise: ['漂亮，这次招架成功！', '稳住啦，给你一朵小红花！'],
};
export class VoicePacks {
  constructor(directory) {
    this.directory = directory;
    this.recent = new Map();
    for (const group of Object.keys(lines))
      fs.mkdirSync(path.join(directory, group), { recursive: true });
  }
  pick(group) {
    const dir = path.join(this.directory, group);
    const formats = {
      '.mp3': 'audio/mpeg',
      '.wav': 'audio/wav',
      '.ogg': 'audio/ogg',
      '.m4a': 'audio/mp4',
    };
    let files = [];
    try {
      files = fs
        .readdirSync(dir, { withFileTypes: true })
        .filter((f) => f.isFile() && formats[path.extname(f.name).toLowerCase()])
        .map((f) => f.name);
    } catch {
      files = [];
    }
    const choices = files.length ? files : lines[group];
    const recent = this.recent.get(group) || [];
    const available = choices.filter((item) => !recent.includes(item));
    const pool = available.length
      ? available
      : [...recent]
          .reverse()
          .filter((item) => choices.includes(item))
          .slice(0, 1);
    const choice = pool[Math.floor(Math.random() * pool.length)];
    this.recent.set(
      group,
      [choice, ...recent.filter((item) => item !== choice)].slice(
        0,
        choices.length
      )
    );
    if (!files.length) return { text: choice };
    const ext = path.extname(choice);
    try {
      return {
        text: path.basename(choice, ext),
        bytes: fs.readFileSync(path.join(dir, choice)),
        mime: formats[ext.toLowerCase()],
      };
    } catch {
      const fallback = lines[group];
      return { text: fallback[Math.floor(Math.random() * fallback.length)] };
    }
  }
}
