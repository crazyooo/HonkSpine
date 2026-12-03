import { deflateSync } from 'node:zlib';
import { createHash } from 'node:crypto';
import {
  mkdir,
  writeFile,
  readFile,
  copyFile,
  readdir,
  rename,
} from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const out = path.join(root, 'assets');
const skip = process.argv.includes('--skip-download');
await mkdir(out, { recursive: true });

function wav(name, seconds, tone) {
  const rate = 22050;
  const samples = Math.floor(seconds * rate);
  const data = Buffer.alloc(44 + samples * 2);
  data.write('RIFF');
  data.writeUInt32LE(data.length - 8, 4);
  data.write('WAVEfmt ', 8);
  data.writeUInt32LE(16, 16);
  data.writeUInt16LE(1, 20);
  data.writeUInt16LE(1, 22);
  data.writeUInt32LE(rate, 24);
  data.writeUInt32LE(rate * 2, 28);
  data.writeUInt16LE(2, 32);
  data.writeUInt16LE(16, 34);
  data.write('data', 36);
  data.writeUInt32LE(samples * 2, 40);
  for (let i = 0; i < samples; i++) {
    const t = i / rate;
    const envelope = Math.min(1, t * 60, (seconds - t) * 14);
    data.writeInt16LE(Math.round(tone(t) * envelope * 10000), 44 + 2 * i);
  }
  return writeFile(path.join(out, name + '.wav'), data);
}
const tau = 2 * Math.PI;
await Promise.all([
  wav('honk', 0.42, (t) =>
    Math.tanh(2 * Math.sin(tau * (270 * t - 90 * t * t)))
  ),
  wav('parry', 0.33, (t) => Math.sin(tau * (580 * t + 520 * t * t))),
  wav('levelup', 0.64, (t) =>
    Math.sin(tau * [523, 659, 784, 1047][Math.min(3, Math.floor(t / 0.16))] * t)
  ),
]);

function chunk(name, bytes) {
  const data = Buffer.alloc(bytes.length + 12);
  data.writeUInt32BE(bytes.length);
  data.write(name, 4);
  bytes.copy(data, 8);
  let crc = 0xffffffff;
  for (const byte of data.subarray(4, -4)) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++)
      crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
  }
  data.writeUInt32BE(~crc >>> 0, data.length - 4);
  return data;
}

function icon() {
  const n = 256;
  const stride = n * 4 + 1;
  const pixels = Buffer.alloc(n * stride);
  for (let y = 0; y < n; y++)
    for (let x = 0; x < n; x++) {
      const ellipse = (cx, cy, a, b) =>
        ((x - cx) / a) ** 2 + ((y - cy) / b) ** 2 <= 1;
      let color;
      if (ellipse(128, 128, 123, 123)) color = [16, 32, 40];
      if (
        ellipse(122, 188, 83, 50) ||
        ellipse(148, 141, 39, 72) ||
        ellipse(148, 90, 59, 56)
      )
        color = [245, 250, 246];
      if (ellipse(178, 112, 48, 16)) color = [255, 160, 62];
      if (ellipse(134, 83, 8, 12) || ellipse(174, 82, 7, 11))
        color = [16, 25, 30];
      if (ellipse(136, 79, 3, 4) || ellipse(176, 78, 3, 4))
        color = [255, 255, 255];
      if (
        Math.abs(x - 146) < 23 &&
        Math.abs(y - 156) <= 3 + Math.abs(x - 146) * 0.41
      )
        color = [9, 116, 86];
      if (color) pixels.set([...color, 255], y * stride + 1 + x * 4);
    }
  const header = Buffer.alloc(13);
  header.writeUInt32BE(n);
  header.writeUInt32BE(n, 4);
  header[8] = 8;
  header[9] = 6;
  return Buffer.concat([
    Buffer.from('89504e470d0a1a0a', 'hex'),
    chunk('IHDR', header),
    chunk('IDAT', deflateSync(pixels)),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}
const png = icon();
await writeFile(path.join(out, 'icon.png'), png);
const ico = Buffer.alloc(22);
ico.writeUInt16LE(1, 2);
ico.writeUInt16LE(1, 4);
ico.writeUInt16LE(1, 10);
ico.writeUInt16LE(32, 12);
ico.writeUInt32LE(png.length, 14);
ico.writeUInt32LE(22, 18);
await writeFile(path.join(out, 'icon.ico'), Buffer.concat([ico, png]));
console.log(
  'Generated honk.wav, parry.wav, levelup.wav, icon.png and icon.ico'
);

const vision = path.join(root, 'node_modules', '@mediapipe', 'tasks-vision');
try {
  const wasm = path.join(out, 'wasm');
  const files = await readdir(path.join(vision, 'wasm'));
  for (const base of ['vision_wasm_internal', 'vision_wasm_nosimd_internal']) {
    for (const ext of ['js', 'wasm'])
      if (!files.includes(base + '.' + ext))
        throw Error('Incomplete WASM distribution');
  }
  await mkdir(wasm, { recursive: true });
  for (const file of files)
    await copyFile(path.join(vision, 'wasm', file), path.join(wasm, file));
  await copyFile(
    path.join(vision, 'vision_bundle.mjs'),
    path.join(out, 'vision_bundle.mjs')
  );
  console.log('Copied local MediaPipe bundle and WASM');
} catch (e) {
  if (!skip || e.code !== 'ENOENT') throw e;
  console.log('Offline generation only. Run npm ci to prepare MediaPipe.');
}
if (!skip) {
  for (const [folder, model] of [
    ['face_landmarker', 'face_landmarker'],
    ['pose_landmarker', 'pose_landmarker_lite'],
  ]) {
    const dest = path.join(out, model + '.task');
    const validate = (bytes) =>
      bytes.length > 1000000 &&
      bytes.includes(Buffer.from('PK\x05\x06', 'binary')) &&
      bytes.includes(Buffer.from('.tflite'));
    const current = await readFile(dest).catch((e) => {
      if (e.code !== 'ENOENT') throw e;
    });
    if (current && validate(current)) continue;
    const url =
      'https://storage.googleapis.com/mediapipe-models/' +
      folder +
      '/' +
      model +
      '/float16/1/' +
      model +
      '.task';
    const response = await fetch(url, { signal: AbortSignal.timeout(120000) });
    if (!response.ok) throw Error('Model download failed: ' + response.status);
    const bytes = Buffer.from(await response.arrayBuffer());
    const checksum = response.headers
      .get('x-goog-hash')
      ?.match(/md5=([^, ]+)/)?.[1];
    if (
      !validate(bytes) ||
      (checksum &&
        checksum !== createHash('md5').update(bytes).digest('base64'))
    )
      throw Error('Invalid model: ' + model);
    await writeFile(dest + '.part', bytes);
    await rename(dest + '.part', dest);
  }
  console.log('Both local task models ready');
}
