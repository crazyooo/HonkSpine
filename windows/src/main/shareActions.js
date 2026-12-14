import { app, clipboard, dialog, nativeImage } from 'electron';
import { writeFile } from 'node:fs/promises';
import path from 'node:path';
import { dayKey } from '../core/statsStore.js';
import { reportPacket, roomPacket } from '../core/sharing.js';

export function preparePacket(kind, state, at) {
  const server = state.settings.server;
  if (kind === 'report') {
    const rank = state.board.findIndex((row) => row.self) + 1;
    return reportPacket(server, at, state.day, rank);
  }
  if (kind === 'room' && state.settings.online && state.room)
    return roomPacket(server, state.room);
  throw Error('请先加入或创建好友房。');
}

// Only the dashboard can call this. The renderer supplies pixels, never a file
// path. Re-encode the known poster size before writing a user-selected PNG.
export async function exportImage(parent, operation, value) {
  const bytes = value?.bytes;
  if (!(bytes instanceof Uint8Array) || bytes.byteLength < 24 || bytes.byteLength > 8 * 1024 * 1024)
    throw Error('没能读取战报图片，请重新打开预览。');
  const data = Buffer.from(bytes);
  if (
    data.subarray(0, 8).toString('hex') !== '89504e470d0a1a0a' ||
    data.toString('ascii', 12, 16) !== 'IHDR' ||
    data.readUInt32BE(16) !== 1080 ||
    data.readUInt32BE(20) !== 1440
  ) throw Error('图片尺寸不对，请重新生成海报。');
  const image = nativeImage.createFromBuffer(data);
  if (image.isEmpty()) throw Error('图片生成失败，请再试一次。');
  if (operation === 'copyImage') {
    clipboard.writeImage(image);
    return true;
  }
  if (operation !== 'saveImage') throw Error('无法识别图片操作。');
  const kind = value.kind === 'room' ? 'Invitation' : 'Report';
  const date = dayKey(new Date());
  const result = await dialog.showSaveDialog(parent, {
    title: '保存大鹅海报',
    defaultPath: path.join(app.getPath('pictures'), 'HonkSpine-' + kind + '-' + date + '.png'),
    filters: [{ name: 'PNG 图片', extensions: ['png'] }],
  });
  if (result.canceled || !result.filePath) return false;
  if (path.extname(result.filePath).toLowerCase() !== '.png')
    throw Error('请用 .png 作为文件后缀。');
  try {
    await writeFile(result.filePath, image.toPNG());
  } catch {
    throw Error('图片未保存，请换一个可写入的目录。');
  }
  return true;
}
