import { randomBytes, randomUUID } from 'node:crypto';

export const defaultServer = 'https://goose.crazymaxcode.com';
export function mapOnlineStatus(phase) {
  switch (phase) {
    case 'good':
      return 'good';
    case 'warning':
    case 'grace':
      return 'warning';
    case 'crit':
      return 'critical';
    case 'paused':
      return 'truce';
    case 'sleep':
      return 'sleeping';
    default:
      return 'offline';
  }
}
export function serverOrigin(value) {
  let url;
  try {
    url = new URL(value || defaultServer);
  } catch {
    throw Error('请输入完整的服务器网址。');
  }
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  if (
    (url.protocol !== 'https:' && !(local && url.protocol === 'http:')) ||
    url.username ||
    url.password ||
    url.pathname !== '/' ||
    url.search ||
    url.hash
  )
    throw Error('服务器需要 HTTPS 地址，本机开发也可使用 HTTP。');
  return url.origin;
}
export class OnlineClient {
  constructor({
    accounts,
    save,
    getSettings,
    getStats,
    onPokes,
    onHeartbeat,
    fetcher = fetch,
  }) {
    Object.assign(this, {
      accounts,
      save,
      getSettings,
      getStats,
      onPokes,
      onHeartbeat,
      fetcher,
    });
    this.queue = Promise.resolve();
  }
  account(origin) {
    if (!this.accounts[origin]) {
      this.accounts[origin] = {
        user_uuid: randomUUID(),
        auth_token: randomBytes(32).toString('hex'),
        room_code: '',
      };
      try {
        this.save();
      } catch (error) {
        delete this.accounts[origin];
        throw error;
      }
    }
    return this.accounts[origin];
  }
  run(work) {
    const s = this.getSettings();
    if (!s.online) return Promise.reject(Error('请先启用联机并保存设置。'));
    const origin = serverOrigin(s.server);
    const request = async () => {
      if (
        !this.getSettings().online ||
        serverOrigin(this.getSettings().server) !== origin
      )
        throw Error('联机设置已变更。');
      return work(origin, this.account(origin), this.getSettings());
    };
    const result = this.queue.then(request);
    this.queue = result.catch(() => {});
    return result;
  }
  async request(origin, route, body, query) {
    const url = new URL('/api/v1/' + route, origin);
    for (const [key, value] of Object.entries(query ?? {}))
      if (value != null) url.searchParams.set(key, value);
    const response = await this.fetcher(url, {
      method: body ? 'POST' : 'GET',
      redirect: 'error',
      signal: AbortSignal.timeout(9000),
      ...(body && {
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      }),
    });
    if (!response.ok) {
      let detail = '';
      try {
        const errJson = await response.json();
        if (typeof errJson?.error === 'string' && errJson.error.trim())
          detail = errJson.error.trim();
      } catch {}
      throw Error(
        detail || '服务器返回 ' + response.status + '，请检查联机设置或口令。'
      );
    }
    return response.json();
  }
  heartbeat() {
    return this.run(async (origin, a, s) => {
      const result = await this.request(origin, 'heartbeat', {
        ...this.getStats(),
        ...a,
        nickname: s.nickname,
        share_global: s.share,
      });
      if (typeof this.onHeartbeat === 'function') this.onHeartbeat(result);
      if (Array.isArray(result.pokes) && result.pokes.length)
        this.onPokes(result.pokes);
      if (
        Object.hasOwn(result, 'room_code') &&
        (result.room_code || '') !== a.room_code
      ) {
        a.room_code = result.room_code || '';
        this.save();
      }
      return result;
    });
  }
  board(mode) {
    return this.run((origin, a) => {
      if (mode === 'room' && !a.room_code) throw Error('请先加入好友房。');
      return this.request(origin, 'leaderboard', null, {
        period: mode === 'weekly' ? 'week' : 'today',
        scope: mode === 'room' ? 'room' : 'global',
        user_uuid: a.user_uuid,
        room_code: mode === 'room' ? a.room_code : undefined,
      });
    });
  }
  room(command, input) {
    return this.run(async (origin, a, s) => {
      const code = input?.trim().toUpperCase();
      if (command === 'join' && !/^[A-Z0-9-]{4,20}$/.test(code || ''))
        throw Error('请输入 4-20 位字母数字或连字符的好友房口令。');
      const route = {
        create: 'rooms',
        join: 'rooms/join',
        leave: 'rooms/leave',
      }[command];
      const result = await this.request(origin, route, {
        user_uuid: a.user_uuid,
        auth_token: a.auth_token,
        nickname: s.nickname,
        room_code: command === 'join' ? code : a.room_code,
      });
      const joined =
        result.room_code ||
        result.room?.room_code ||
        (command === 'join' && code);
      if (command !== 'leave' && !joined) throw Error('服务器未返回房间口令。');
      a.room_code = command === 'leave' ? '' : joined;
      this.save();
      return a.room_code;
    });
  }
  poke(target) {
    return this.run((origin, a) => {
      if (typeof target !== 'string' || !target || target === a.user_uuid)
        throw Error('请选择另一位玩家。');
      return this.request(origin, 'poke', {
        user_uuid: a.user_uuid,
        auth_token: a.auth_token,
        target_uuid: target,
      });
    });
  }
}
