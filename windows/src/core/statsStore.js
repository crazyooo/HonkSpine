const clean = (x) => (Number.isFinite(x) && x > 0 ? x : 0);
// A minute or server-day window can start after the local XP was earned.
// Preserve debits in those buckets. Only the displayed score has a zero floor.
const signed = (x) => (Number.isFinite(x) ? x : 0);
export const levelFor = (xp) => 1 + Math.floor(Math.sqrt(clean(xp) / 100));
export function dayKey(date) {
  const p = (v) => String(v).padStart(2, '0');
  return (
    date.getFullYear() + '-' + p(date.getMonth() + 1) + '-' + p(date.getDate())
  );
}
export function utcOffsetDayKey(date, offsetHours = 8) {
  const shifted = new Date(date.getTime() + offsetHours * 3600000);
  const p = (v) => String(v).padStart(2, '0');
  return (
    shifted.getUTCFullYear() +
    '-' +
    p(shifted.getUTCMonth() + 1) +
    '-' +
    p(shifted.getUTCDate())
  );
}
const hourMs = 3600000;
const validOffset = (n) => Number.isInteger(n) && Math.abs(n) < 24;
function midnightHour(key, offset) {
  return Date.parse(key + 'T00:00:00Z') / hourMs - offset;
}

function fresh() {
  return {
    xp: 0,
    goodSeconds: 0,
    longestStreak: 0,
    critiques: 0,
    perfectParries: 0,
    minutes: {},
    remainder: 0,
  };
}
export class StatsStore {
  constructor(data = {}) {
    this.data = {
      totalXP: 0,
      spentXP: 0,
      days: {},
      serverDays: {},
      serverDayKey: null,
      lastStretchAt: null,
      ...data,
    };
    this.data.serverDays ??= {};
    this.data.serverWindows ??= {};
    if (!validOffset(this.data.serverOffsetHours)) this.data.serverOffsetHours = 8;
    this.breakStreak();
  }
  day(at) {
    const id = dayKey(at);
    const day = (this.data.days[id] ??= fresh());
    day.minutes ??= {};
    return day;
  }
  activeServerDayKey(at) {
    return utcOffsetDayKey(at, this.data.serverOffsetHours);
  }
  resetServerClock() {
    this.data.serverOffsetHours = 8;
    this.data.serverDayKey = null;
  }
  correctServerClock(key, offset, at = new Date()) {
    // A 409 can change the clock, never the score. Do not send an arbitrary
    // historical day's stats if a misconfigured server asks for them.
    if (!validOffset(offset) || key !== utcOffsetDayKey(at, offset)) return false;
    this.data.serverOffsetHours = offset;
    return true;
  }
  serverWindow(hour) {
    // The v0.3 ledger used UTC+8. Seed matching windows only, without
    // rewriting or duplicating historical totals in other time zones.
    const legacy = utcOffsetDayKey(new Date(hour * hourMs));
    const xp = midnightHour(legacy, 8) === hour ? clean(this.data.serverDays[legacy]) : 0;
    return { xp, longestStreak: 0, critiques: 0, perfectParries: 0 };
  }
  currentWindows(at) {
    // The server supports integer UTC offsets, so only 24 different day
    // starts are possible. Keep two days of compact totals. This also lets
    // a first sync after offline play choose the right day without a frame log.
    const hour = Math.floor(at.getTime() / hourMs);
    if (this.hour !== hour) {
      this.hour = hour;
      for (const key of Object.keys(this.data.serverWindows)) {
        if (+key < hour - 47) {
          delete this.data.serverWindows[key];
          delete this.serverRuns[key];
        }
      }
      this.windows = Array.from({ length: 24 }, (_, i) => {
        const start = hour - i;
        const row = this.data.serverWindows[start] ??= this.serverWindow(start);
        return { start, row };
      });
    }
    return this.windows;
  }
  onlineDay(at) {
    const key = this.activeServerDayKey(at);
    const start = midnightHour(key, this.data.serverOffsetHours);
    const row = this.data.serverWindows[start] ?? this.serverWindow(start);
    return {
      day_key: key,
      today_xp: Math.floor(clean(row.xp)),
      longest_streak: Math.floor(clean(row.longestStreak)),
      critiques: clean(row.critiques),
      perfect_parries: clean(row.perfectParries),
    };
  }
  onlineDayXP(at) {
    return this.onlineDay(at).today_xp;
  }
  syncServerDay(serverDayKey, acceptedTodayXP, offsetHours) {
    if (typeof serverDayKey !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(serverDayKey)) return;
    const offset = validOffset(offsetHours) ? offsetHours : this.data.serverOffsetHours;
    const start = midnightHour(serverDayKey, offset);
    if (!Number.isFinite(start)) return;
    this.data.serverOffsetHours = offset;
    this.data.serverDayKey = serverDayKey;
    const row = this.data.serverWindows[start] ??= this.serverWindow(start);
    if (clean(acceptedTodayXP) > clean(row.xp)) row.xp = acceptedTodayXP;
  }
  record(seconds, at) {
    // Reject gaps, disconnected observations and backwards time from callers.
    if (!(seconds > 0 && seconds <= 6)) return 0;
    const day = this.day(at);
    this.streak += seconds;
    const today = dayKey(at);
    if (this.streakDay !== today) {
      this.streakDay = today;
      this.dailyStreak = 0;
    }
    this.dailyStreak += seconds;
    for (const { start, row } of this.currentWindows(at)) {
      const run = (this.serverRuns[start] ?? 0) + seconds;
      this.serverRuns[start] = run;
      row.longestStreak = Math.max(clean(row.longestStreak), run);
    }
    day.goodSeconds = clean(day.goodSeconds) + seconds;
    day.longestStreak = Math.max(this.dailyStreak, clean(day.longestStreak));
    const minute = at.getHours() * 60 + at.getMinutes();
    const accumulated = clean(day.remainder) + seconds;
    const earned = Math.floor(accumulated / 6);
    day.remainder = accumulated - earned * 6;
    this.addXP(earned, at, minute);
    return earned;
  }
  addXP(xp, at, minute = at.getHours() * 60 + at.getMinutes()) {
    const amount = clean(xp);
    if (!amount) return;
    const day = this.day(at);
    day.xp = clean(day.xp) + amount;
    day.minutes[minute] = signed(day.minutes[minute]) + amount;
    for (const { row } of this.currentWindows(at)) row.xp = signed(row.xp) + amount;
    this.data.totalXP += amount;
  }
  breakStreak() {
    this.streak = 0;
    this.dailyStreak = 0;
    this.streakDay = null;
    this.serverRuns = {};
  }
  event(name, at) {
    const key = { crit: 'critiques', perfectParry: 'perfectParries' }[name];
    if (key) {
      const day = this.day(at);
      day[key] = clean(day[key]) + 1;
      for (const { row } of this.currentWindows(at)) row[key]++;
    }
  }
  get balance() {
    return Math.max(0, this.data.totalXP - this.data.spentXP);
  }
  // These one-off rewards and purchases are committed synchronously. A failed
  // write leaves the live ledger, cached rows, streak and cooldown untouched.
  commit(change, persist) {
    const next = new StatsStore(structuredClone(this.data));
    if (!change(next)) return false;
    persist(next.data);
    this.data = next.data;
    this.hour = undefined;
    this.windows = undefined;
    return true;
  }
  buyQuietBreak(at, persist) {
    return this.commit((next) => {
      if (!next.spendXP(10, at)) return false;
      next.data.bribeUntil = at.getTime() + 300000;
      return true;
    }, persist);
  }
  spendXP(cost, at = new Date()) {
    if (!Number.isSafeInteger(cost) || cost <= 0 || cost > this.balance)
      return false;
    // Match the Mac ledger: previous days can fund a break, but their scores
    // stay intact. The current day's balance cannot go below zero.
    const day = this.day(at);
    const debit = Math.min(cost, clean(day.xp));
    if (debit) {
      const minute = at.getHours() * 60 + at.getMinutes();
      day.xp -= debit;
      day.minutes[minute] = signed(day.minutes[minute]) - debit;
      for (const { row } of this.currentWindows(at)) row.xp = signed(row.xp) - debit;
    }
    this.data.spentXP += cost;
    return true;
  }
  claimStretchReward(at) {
    if (
      this.data.lastStretchAt != null &&
      at.getTime() - this.data.lastStretchAt < 1800000
    )
      return false;
    this.data.lastStretchAt = at.getTime();
    this.addXP(100, at);
    return true;
  }
  yesterdayAt(at) {
    const prev = new Date(at);
    prev.setDate(prev.getDate() - 1);
    const d = this.data.days[dayKey(prev)];
    if (!d) return 0;
    const minute = at.getHours() * 60 + at.getMinutes();
    // Older entries grouped awards by hour. Include only completed slots.
    return Math.max(0,
      Object.entries(d.minutes ?? {}).reduce(
        (n, [k, v]) => n + (+k <= minute && Number.isFinite(v) ? v : 0),
        0
      ) +
      Object.entries(d.hourlyXP ?? {}).reduce(
        (n, [k, v]) => n + (+k < at.getHours() ? clean(v) : 0),
        0
      )
    );
  }
}
