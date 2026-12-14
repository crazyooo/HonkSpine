/**
 * Start the unpacked application with a fresh temporary profile. No real
 * settings, camera, clipboard, online account, or desktop shortcuts are used.
 * With no executable argument, exercise the installed development Electron.
 */
import { randomUUID } from 'node:crypto';
import { spawn } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';

const executable = process.argv[2] ? path.resolve(process.argv[2]) : createRequire(import.meta.url)('electron');
const id = randomUUID();
const temp = path.join(os.tmpdir(), 'HonkSpine-smoke-' + id);
const coldLink = 'honkspine://join/GOOSE-WIN2?server=https%3A%2F%2Fgoose.crazymaxcode.com';
const child = spawn(executable, [
  ...(process.argv[2] ? [] : ['.']),
  '--honk-smoke-test',
  '--',
  coldLink,
], {
  stdio: 'inherit',
  env: { ...process.env, HONKSPINE_SMOKE_SESSION: id },
});
const timer = setTimeout(() => {
  console.error('HonkSpine took longer than 60s to complete the desktop check.');
  child.kill();
}, 60_000);
try {
  const code = await new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('exit', resolve);
  });
  const checks = JSON.parse(await readFile(path.join(temp, 'result.json'), 'utf8'));
  if (code !== 0 || checks.ok !== true)
    throw Error(checks.error || 'Desktop process exited with code ' + code);
  console.log('HonkSpine desktop smoke passed', checks);
  if (process.env.HONKSPINE_SMOKE_SCREENSHOTS === '1')
    console.log('Isolated screenshots:', temp);
} finally {
  clearTimeout(timer);
}
