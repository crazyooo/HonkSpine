const clean = (x) => (Number.isFinite(x) && x > 0 ? x : 0);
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
    this.streak = 0;
  }
  day(at) {
    const id = dayKey(at);
    const day = (this.data.days[id] ??= fresh());
    day.minutes ??= {};
    return day;
  }
  activeServerDayKey(at) {
    return this.data.serverDayKey || utcOffsetDayKey(at, 8);
  }
  onlineDayXP(at) {
    const key = this.activeServerDayKey(at);
    if (Object.hasOwn(this.data.serverDays, key))
      return clean(this.data.serverDays[key]);
    return clean(this.day(at).xp);
  }
  syncServerDay(serverDayKey, acceptedTodayXP) {
    if (typeof serverDayKey === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(serverDayKey)) {
      this.data.serverDayKey = serverDayKey;
      const current = clean(this.data.serverDays[serverDayKey]);
      const accepted = clean(acceptedTodayXP);
      this.data.serverDays[serverDayKey] = Math.max(current, accepted);
    }
  }
  record(seconds, at) {
    // Reject gaps, disconnected observations and backwards time from callers.
    if (!(seconds > 0 && seconds <= 6)) return 0;
    const day = this.day(at);
    this.streak += seconds;
    day.goodSeconds = clean(day.goodSeconds) + seconds;
    day.longestStreak = Math.max(this.streak, clean(day.longestStreak));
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
    day.minutes[minute] = clean(day.minutes[minute]) + amount;
    const serverKey = this.activeServerDayKey(at);
    this.data.serverDays[serverKey] =
      clean(this.data.serverDays[serverKey]) + amount;
    this.data.totalXP += amount;
  }
  breakStreak() {
    this.streak = 0;
  }
  event(name, at) {
    const key = { crit: 'critiques', perfectParry: 'perfectParries' }[name];
    if (key) {
      const day = this.day(at);
      day[key] = clean(day[key]) + 1;
    }
  }
  get balance() {
    return Math.max(0, this.data.totalXP - this.data.spentXP);
  }
  spendXP(cost) {
    if (!Number.isSafeInteger(cost) || cost <= 0 || cost > this.balance)
      return false;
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
    return (
      Object.entries(d.minutes ?? {}).reduce(
        (n, [k, v]) => n + (+k <= minute ? clean(v) : 0),
        0
      ) +
      Object.entries(d.hourlyXP ?? {}).reduce(
        (n, [k, v]) => n + (+k < at.getHours() ? clean(v) : 0),
        0
      )
    );
  }
}
