// A preview is a UI session only. It never enters the posture/XP state machine.
export class ReminderSession {
  current = null;
  timer = null;

  constructor(ui, changed, clock = globalThis) {
    this.ui = ui;
    this.changed = changed;
    this.clock = clock;
  }

  show(corner, reason, preview = false) {
    if (preview && this.current) return false;
    this.close();
    const session = { corner, reason, preview };
    this.current = session;
    try {
      this.ui.showAlerts(corner, () => {
        if (this.current !== session) return;
        this.close();
        this.changed();
      }, preview);
    } catch (error) {
      this.close();
      throw error;
    }
    if (preview) {
      this.timer = this.clock.setTimeout(() => {
        if (this.current !== session) return;
        this.close();
        this.changed();
      }, 7500);
    }
    return true;
  }

  accepts(action) {
    if (!this.current) return false;
    if (action === 'dismiss') return true;
    if (this.current.preview) return false;
    if (action === 'bribe') return this.current.confirming === true;
    return ['calibrate', 'truce', 'confirmBreak', 'cancelBreak'].includes(action);
  }

  confirmBreak(enabled) {
    if (!this.current || this.current.preview) return;
    this.current.confirming = enabled;
    this.changed();
  }

  close() {
    if (this.timer !== null) this.clock.clearTimeout(this.timer);
    this.timer = null;
    this.current = null;
    this.ui.closeAlerts();
  }
}
