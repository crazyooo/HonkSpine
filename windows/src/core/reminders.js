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
    const finish = () => {
      if (this.current !== session) return;
      this.close();
      this.changed();
    };
    try {
      // A hung window must not lock out previews. Once painted, the visible
      // demo gets its own full 7.5 seconds, regardless of cold-start time.
      if (preview) this.timer = this.clock.setTimeout(() => {
        if (!session.previewReady) finish();
      }, 7500);
      this.ui.showAlerts(corner, finish, preview, () => {
        if (!preview || this.current !== session || session.previewReady) return;
        session.previewReady = true;
        this.clock.clearTimeout(this.timer);
        this.timer = this.clock.setTimeout(finish, 7500);
        this.changed();
      });
    } catch (error) {
      this.close();
      throw error;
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
