export class PostureStateMachine {
  constructor() {
    this.reset();
  }
  reset() {
    this.phase = 'ready';
    this.badSince =
      this.goodSince =
      this.absentSince =
      this.nextCrit =
      this.lastTime =
        null;
    this.critCount = this.recovery = 0;
    this.wasGood = false;
  }
  step(
    now,
    assessment,
    {
      locked = false,
      paused = false,
      idle = 0,
      calibrated = true,
      present = assessment != null,
    } = {}
  ) {
    const elapsed = this.lastTime == null ? 0 : now - this.lastTime;
    let didReset = false;
    if (elapsed < 0 || elapsed > 6) {
      this.reset();
      didReset = true;
    }
    const dt = Math.max(0, Math.min(6, elapsed));
    this.lastTime = now;
    const out = { event: null, goodSeconds: 0, reset: didReset };
    if (paused || locked || idle >= 600 || !present || !calibrated) {
      this.absentSince = present ? null : (this.absentSince ?? now);
      this.phase = paused
        ? 'paused'
        : locked || idle >= 600 || (!present && now - this.absentSince >= 15)
          ? 'sleep'
          : !present
            ? 'away'
            : 'ready';
      this.badSince = this.goodSince = this.nextCrit = null;
      this.wasGood = false;
      this.critCount = this.recovery = 0;
      return out;
    }
    this.absentSince = null;
    if (assessment.bad) {
      this.wasGood = false;
      this.goodSince = null;
      this.recovery = 0;
      this.badSince ??= now;
      const seconds = now - this.badSince;
      this.phase = seconds < 10 ? 'grace' : seconds < 25 ? 'warning' : 'crit';
      if (
        this.phase === 'crit' &&
        (this.nextCrit == null || now >= this.nextCrit)
      ) {
        out.event = 'crit';
        this.nextCrit =
          now + Math.min(300, 30 * 2 ** Math.min(this.critCount++, 4));
      }
    } else {
      if (this.badSince != null) {
        this.goodSince ??= now;
        this.recovery = Math.max(0, now - this.goodSince);
        if (this.recovery < 2) return out;
        if (this.phase === 'warning') out.event = 'perfectParry';
        this.badSince = this.goodSince = this.nextCrit = null;
        this.critCount = 0;
      }
      if (this.wasGood) out.goodSeconds = dt;
      this.wasGood = true;
      this.phase = 'good';
    }
    return out;
  }
}

export class StretchExercise {
  constructor(center, startedAt) {
    this.center = center;
    this.start = startedAt;
    this.changed = startedAt;
    this.step = 0;
    this.completed = false;
    this.label = '慢慢向右转头，如无响应可试另一侧。';
  }
  update(yaw, now) {
    if (this.completed) return { status: 'done' };
    const elapsed = now - this.start;
    if (elapsed > 60) return { status: 'timeout' };
    const rel = yaw - this.center;
    if (this.step < 4) {
      const hit = [rel < -12, Math.abs(rel) < 7, rel > 12, Math.abs(rel) < 7][
        this.step
      ];
      if (hit && now - this.changed >= 0.45) {
        this.step++;
        this.changed = now;
      }
    }
    if (this.step >= 4) {
      if (elapsed >= 15) {
        this.completed = true;
        return { status: 'complete' };
      }
      const left = Math.ceil(15 - elapsed);
      this.label = `动作到位！再保持端坐放松 ${left} 秒完成 15 秒颈椎操`;
      return { status: 'active' };
    }
    this.label = [
      '向一侧慢慢转头',
      '缓慢回正',
      '向另一侧慢慢转头',
      '回到正中',
    ][this.step];
    return { status: 'active' };
  }
}
