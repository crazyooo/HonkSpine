import { randomBytes, randomUUID } from 'node:crypto';

import { codeForServer, roomCode, serverOrigin } from '../core/sharing.js';
export { defaultServer, serverOrigin } from '../core/sharing.js';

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
export class OnlineClient {
  constructor({
    accounts,
    save,
    getSettings,
    getStats,
    onPokes,
    onHeartbeat,
    applyServerClock,
    fetcher = fetch,
  }) {
    Object.assign(this, {
      accounts,
      save,
      getSettings,
      getStats,
      onPokes,
      onHeartbeat,
      applyServerClock,
      fetcher,
    });
    this.queue = Promise.resolve();
  }
  invalidateClock() {
    this.clock = null;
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
  run(work, roomConsent = null) {
    const s = this.getSettings();
    const online = s.online;
    if (!online && !roomConsent) return Promise.reject(Error('请先启用联机并保存设置。'));
    const origin = serverOrigin(s.server);
    // Only a user-confirmed room operation may run before global sync is on.
    // A failed join leaves the device offline and never starts a heartbeat.
    if (roomConsent && (online || roomConsent.server !== origin))
      return Promise.reject(Error('联机设置已变更，请重新确认。'));
    const check = () => {
      const current = this.getSettings();
      if (current.online !== online || serverOrigin(current.server) !== origin ||
          current.share !== s.share || current.nickname !== s.nickname)
        throw Error('联机设置已变更。');
    };
    const request = async () => {
      check();
      return work(origin, this.account(origin), roomConsent ?? this.getSettings(), check);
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
      let errJson;
      try {
        errJson = await response.json();
        if (typeof errJson?.error === 'string' && errJson.error.trim())
          detail = errJson.error.trim();
      } catch {}
      const error = Error(
        detail || '服务器返回 ' + response.status + '，请检查联机设置或口令。'
      );
      if (route === 'heartbeat' && response.status === 409 && errJson)
        error.dayConflict = { key: errJson.day_key, offset: errJson.tz_offset_hours };
      throw error;
    }
    return response.json();
  }
  heartbeat() {
    return this.run(async (origin, a, s, check) => {
      // Equal calendar labels do not imply equal day windows. Resolve the
      // active server's clock before the very first score, also after a switch.
      if (this.clock?.origin !== origin) {
        const day = await this.request(origin, 'leaderboard', null, { limit: 1 });
        check();
        const offset = day.tz_offset_hours ?? 8;
        if (!this.applyServerClock(day.day_key, offset))
          throw Error('服务器与电脑的日期不一致，请检查时间后重试。');
        this.clock = { origin, offset };
      }
      const send = (stats) => this.request(origin, 'heartbeat', {
        ...stats,
        tz_offset_hours: this.clock.offset,
        user_uuid: a.user_uuid,
        auth_token: a.auth_token,
        room_code: a.room_code,
        nickname: s.nickname,
        share_global: s.share === true,
      });
      const initial = this.getStats();
      let result;
      try {
        result = await send(initial);
      } catch (error) {
        check();
        const conflict = error.dayConflict;
        if (!conflict || !initial.day_key ||
            (conflict.key === initial.day_key && conflict.offset === this.clock?.offset) ||
            !this.applyServerClock(conflict.key, conflict.offset)) throw error;
        this.clock = { origin, offset: conflict.offset };
        // Recalculate all daily fields together. A retry is allowed only
        // once, only for the same server and only for its reported date.
        const corrected = this.getStats();
        if (corrected.day_key !== conflict.key) throw error;
        result = await send(corrected);
      }
      check();
      if (result.tz_offset_hours != null && result.tz_offset_hours !== this.clock?.offset)
        this.invalidateClock();
      if (typeof this.onHeartbeat === 'function') this.onHeartbeat(result);
      if (Array.isArray(result.pokes) && result.pokes.length)
        this.onPokes(result.pokes);
      if (
        Object.hasOwn(result, 'room_code') &&
        (result.room_code || '') !== a.room_code
      ) {
        a.room_code = result.room_code ? roomCode(result.room_code) : '';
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
        room_code: mode === 'room' ? a.room_code : undefined,
      });
    });
  }
  room(command, input, roomConsent = null) {
    if (roomConsent && !['create', 'join'].includes(command))
      return Promise.reject(Error('无法识别房间操作。'));
    return this.run(async (origin, a, s, check) => {
      const code = command === 'join' ? codeForServer(input, origin) : '';
      const route = {
        create: 'rooms',
        join: 'rooms/join',
        leave: 'rooms/leave',
      }[command];
      if (!['create', 'join', 'leave'].includes(command)) throw Error('无法识别房间操作。');
      const result = await this.request(origin, route, {
        user_uuid: a.user_uuid,
        auth_token: a.auth_token,
        nickname: s.nickname,
        share_global: s.share === true,
        room_code: command === 'join' ? code : a.room_code,
      });
      const joined =
        result.room_code ||
        result.room?.room_code ||
        (command === 'join' && code);
      if (command !== 'leave' && !joined) throw Error('服务器未返回房间口令。');
      a.room_code = command === 'leave' ? '' : roomCode(joined);
      this.save();
      check();
      return a.room_code;
    }, roomConsent);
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
