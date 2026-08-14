(function () {
  let ctx = null;
  let enabled = true;

  function ac() {
    if (!ctx) {
      try { ctx = new (window.AudioContext || window.webkitAudioContext)(); } catch (e) { return null; }
    }
    if (ctx && ctx.state === 'suspended') ctx.resume();
    return ctx;
  }

  function beep(freqs, dur, type, gain, pitch) {
    if (!enabled) return;
    const a = ac();
    if (!a) return;
    const p = pitch || 1;
    const t0 = a.currentTime;
    freqs.forEach((f, i) => {
      const o = a.createOscillator();
      const g = a.createGain();
      o.type = type || 'sine';
      o.frequency.value = f * p;
      const st = t0 + i * (dur * 0.5);
      g.gain.setValueAtTime(0, st);
      g.gain.linearRampToValueAtTime((gain || 0.05), st + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, st + dur);
      o.connect(g); g.connect(a.destination);
      o.start(st); o.stop(st + dur);
    });
  }

  window.Sfx = {
    get enabled() { return enabled; },
    setEnabled(v) { enabled = !!v; },
    hover() { beep([1046], 0.05, 'sine', 0.02); },
    move() { beep([784], 0.05, 'sine', 0.022); },
    select(pitch) { beep([523, 784], 0.1, 'sine', 0.045, pitch); },
    open() { beep([392, 523, 784], 0.18, 'sine', 0.05); },
    create() { beep([523, 659, 784, 1046], 0.16, 'sine', 0.045); },
    peel() { beep([300, 180], 0.22, 'sawtooth', 0.03); },
    warn() { beep([330, 220], 0.18, 'square', 0.04); },
    confirm(pitch) { beep([523, 659, 880], 0.2, 'sine', 0.05, pitch); },
  };
})();
