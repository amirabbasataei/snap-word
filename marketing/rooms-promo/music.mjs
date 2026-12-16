// The promo's music, synthesised from scratch (no samples, nothing to license).
//   node music.mjs [out.wav]
// Warm, laid-back pop in D major, 80 BPM: one beat = 0.75 s, so every cut of promo.js
// (multiples of 0.75 s) falls on a beat, and the form follows the scenes.
// Written in units of two beats (BAR, 1.5 s, one chord) of eight steps.
import { writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const SR = 48000, N = Math.round(1733 / 30 * SR), BAR = 1.5, STEP = BAR / 8;

// First unit, length in units. Half units (one beat) are small fills into the next section.
const FORM = [
  { at: 0, len: 3, kind: 'intro' },     // hook
  { at: 3, len: 9, kind: 'drop' },      // list, private room, table
  { at: 12, len: 6.5, kind: 'verse' },  // the two modes
  { at: 18.5, len: 4, kind: 'break' },  // ک: choose
  { at: 22.5, len: 7.5, kind: 'drop' }, // ق, ش, ف
  { at: 30, len: 3.5, kind: 'build' },  // the creator picks the letters
  { at: 33.5, len: 2, kind: 'win' },    // win
  { at: 35.5, len: 1.5, kind: 'outro' },// end card, final chord at bar 37
];
const CHORDS = [ // G, A, F#m, Bm
  { bass: 31, notes: [55, 59, 62, 66] }, { bass: 33, notes: [57, 61, 64, 69] },
  { bass: 30, notes: [54, 57, 61, 64] }, { bass: 35, notes: [54, 59, 62, 66] },
];
// Melody as [step, midi] per unit.
const HOOK = [
  [[0, 74], [2, 76], [3, 78], [6, 76]], [[0, 76], [3, 73], [6, 76]],
  [[0, 78], [2, 76], [3, 73], [6, 76]], [[0, 74], [3, 71], [6, 74]],
  [[0, 78], [2, 81], [3, 83], [6, 81]], [[0, 81], [3, 78], [6, 76]],
  [[0, 78], [2, 76], [3, 73], [6, 76]], [[0, 74], [4, 78], [6, 83]],
];
const VERSE = [[[0, 78], [4, 74], [6, 76]], [[0, 76], [4, 73]], [[0, 81], [4, 78], [6, 76]], [[0, 74], [4, 71]]];

// ---- tools -------------------------------------------------------------------
const hz = m => 440 * 2 ** ((m - 69) / 12), TAU = Math.PI * 2;
let seed = 7; const noise = () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2147483648 - 1; };
const bus = () => [new Float32Array(N), new Float32Array(N)];
const drums = bus(), low = bus(), chords = bus(), lead = bus(), fx = bus(), wet = bus(), echo = bus();
const put = (b, i, v, pan = 0) => { if (i >= 0 && i < N) { b[0][i] += v * (1 - Math.max(0, pan)); b[1][i] += v * (1 + Math.min(0, pan)); } };
// State-variable filter; run() returns low, band and high in this.l / b / h.
class Svf {
  s1 = 0; s2 = 0;
  set(fc, q) { const g = Math.tan(Math.PI * Math.min(fc, 20000) / SR); this.k = 1 / q; this.a1 = 1 / (1 + g * (g + this.k)); this.a2 = g * this.a1; this.a3 = g * this.a2; return this; }
  run(x) { const v3 = x - this.s2, v1 = this.a1 * this.s1 + this.a2 * v3, v2 = this.s2 + this.a2 * this.s1 + this.a3 * v3;
    this.s1 = 2 * v1 - this.s1; this.s2 = 2 * v2 - this.s2; this.l = v2; this.b = v1; this.h = x - this.k * v1 - v2; return this; }
}
const play = (t, dur, f) => { const a = Math.round(t * SR), n = Math.round(dur * SR); for (let j = 0; j < n && a + j < N; j++) f(a + j, j / SR, j / n); };
const saw = (p, dt) => { let v = 2 * p - 1; if (p < dt) { const x = p / dt; v -= x + x - x * x - 1; } else if (p > 1 - dt) { const x = (p - 1) / dt; v -= x * x + x + x + 1; } return v; };

// ---- drums ---------------------------------------------------------------------
const kicks = [];
function kick(t, g = 1) {
  kicks.push(t); let p = 0;
  play(t, .34, (i, s) => { p += (46 + 150 * Math.exp(-s * 34)) / SR;
    put(drums, i, g * .85 * Math.tanh(1.6 * Math.sin(TAU * p) * Math.exp(-s * 9.5) * Math.min(1, (.34 - s) / .03) + noise() * .35 * Math.exp(-s * 500))); });
}
function clap(t, g = 1) {
  const f = [new Svf().set(1700, .9), new Svf().set(1900, .9)], hp = [new Svf().set(5200, .7), new Svf().set(5000, .7)];
  play(t, .3, (i, s) => {
    const e = s < .022 ? Math.exp(-(s % .011) * 170) : Math.exp(-(s - .022) * 24), body = Math.sin(TAU * 195 * s) * Math.exp(-s * 32) * .35;
    for (let c = 0; c < 2; c++) { const x = noise(), v = g * .62 * (e * (f[c].run(x).b * 1.1 + hp[c].run(x).h * .22) + body); drums[c][i] += v; wet[c][i] += v * .22; }
  });
}
const snap = (t, g = 1) => { const f = new Svf().set(2600, 3); play(t, .09, (i, s) => { const v = g * .5 * f.run(noise()).b * Math.exp(-s * 60); put(drums, i, v, .15); put(wet, i, v * .5); }); };
const hat = (t, g = 1, open = false, pan = .2) => { const f = new Svf().set(8200, .8); play(t, open ? .22 : .06, (i, s, k) => put(drums, i, g * .26 * f.run(noise()).h * Math.exp(-s * (open ? 13 : 75)) * (1 - k), pan)); };
function crash(t, g = 1) {
  const f = [new Svf().set(4300, .7), new Svf().set(4700, .7)];
  play(t, 2.2, (i, s, k) => { for (let c = 0; c < 2; c++) fx[c][i] += g * .16 * f[c].run(noise()).h * Math.exp(-s * 2.1) * (1 - k); });
  let p = 0; play(t, .9, (i, s, k) => { p += (34 + 40 * Math.exp(-s * 9)) / SR; put(fx, i, g * .38 * Math.sin(TAU * p) * Math.exp(-s * 4) * (1 - k)); });
}
function riser(t, dur, g = 1) {
  const f = [new Svf(), new Svf()]; let p = 0;
  play(t, dur, (i, s, k) => {
    if (s === 0 || i % 32 === 0) f.forEach((x, c) => x.set(350 * 26 ** k * (1 + c * .05), 1.6));
    p = (p + 220 * 4 ** k / SR) % 1; const e = k * k * Math.min(1, (1 - k) * 60);
    for (let c = 0; c < 2; c++) fx[c][i] += g * e * (.2 * f[c].run(noise()).b + .035 * saw(p, .01));
  });
}
const roll = (t, steps, g = 1) => { for (let k = 0; k < steps; k++) clap(t + k * STEP, g * (.18 + .5 * k / steps)); };

// ---- pitched -------------------------------------------------------------------
function bass(t, m, dur, g = 1) { // 808 with enough overtones for phone speakers
  const f = hz(m); let p = 0;
  play(t, dur, (i, s) => { p += f * (1 + .8 * Math.exp(-s * 70)) / SR; const e = Math.min(1, s / .004) * Math.min(1, (dur - s) / .025) * Math.exp(-s * 1.1);
    put(low, i, g * .42 * e * (Math.tanh(2.4 * Math.sin(TAU * p)) + .3 * Math.tanh(3 * Math.sin(TAU * 2 * p)) * Math.exp(-s * 5))); });
}
const DETUNE = [-.17, -.11, -.05, 0, .06, .12, .18];
function supersaw(t, notes, dur, { cut = 5000, g = 1, attack = .004, wetness = .25 } = {}) {
  const v = notes.flatMap(m => DETUNE.map((d, k) => ({ inc: hz(m + d) / SR, p: Math.abs(noise()), l: .5 - k % 3 * .22 + .22, r: .5 + k % 3 * .22 - .22 })));
  const f = [new Svf(), new Svf()];
  play(t, dur + .09, (i, s) => {
    if (s === 0 || i % 16 === 0) { const c = cut * (.45 + .55 * Math.exp(-s * 7)); f[0].set(c, .9); f[1].set(c * 1.03, .9); }
    let L = 0, R = 0;
    for (const o of v) { o.p += o.inc; if (o.p >= 1) o.p -= 1; const x = saw(o.p, o.inc); L += x * o.l; R += x * o.r; }
    const e = g * .05 * Math.min(1, s / attack) * (s > dur ? 1 - (s - dur) / .09 : 1);
    L = f[0].run(L).l * e; R = f[1].run(R).l * e;
    chords[0][i] += L; chords[1][i] += R; wet[0][i] += L * wetness; wet[1][i] += R * wetness;
  });
}
function bell(t, m, g = 1, { bright = 1, pan = 0 } = {}) { // marimba-like pluck + a sine octave
  const f = hz(m);
  play(t, 1.3, (i, s, k) => {
    const v = g * .2 * (1 - k) * Math.min(1, s / .002) * (Math.sin(TAU * f * s + bright * 2.2 * Math.exp(-s * 26) * Math.sin(TAU * f * 3.01 * s)) * Math.exp(-s * 4.2) + .35 * Math.sin(TAU * 2 * f * s) * Math.exp(-s * 10));
    put(lead, i, v, pan); put(wet, i, v * .3); put(echo, i, v * .3);
  });
}
function synthLead(t, m, dur, g = 1) { // doubles the hook in the drops
  const inc = [hz(m - .07) / SR, hz(m + .07) / SR, hz(m - 12) / SR], p = [.1, .6, .3], f = new Svf();
  play(t, dur + .05, (i, s) => {
    if (s === 0 || i % 16 === 0) f.set(1500 + 5200 * Math.exp(-s * 11), 1.1);
    let x = 0; for (let k = 0; k < 3; k++) { p[k] = (p[k] + inc[k]) % 1; x += saw(p[k], inc[k]) * (k === 2 ? .5 : 1); }
    const v = g * .06 * f.run(x).l * Math.min(1, s / .004) * (s > dur ? 1 - (s - dur) / .05 : 1); put(lead, i, v); put(echo, i, v * .25); put(wet, i, v * .15);
  });
}

// ---- the arrangement --------------------------------------------------------------
const STABS = [[0, 2.7], [3, 2.7], [6, 1.8]]; // chords, locked to the hook
for (const { at, len, kind } of FORM) {
  const t0 = at * BAR, whole = Math.floor(len), fill = len - whole;
  if (kind === 'drop' || kind === 'win' || kind === 'outro') crash(t0, kind === 'win' ? 1 : .7);
  for (let b = 0; b < whole; b++) {
    const t = t0 + b * BAR, c = CHORDS[b % 4], odd = b % 2, last = b === whole - 1;
    const step = s => t + (s + (s % 2 === 1 ? .12 : 0)) * STEP; // off-steps lean back a little
    const full = kind === 'drop' || kind === 'win' || kind === 'outro';

    if (full) {
      (kind === 'drop' ? [[0, 7], [2]][odd] : [[0, 3], [0, 2]][odd]).forEach(s => kick(step(s), s ? .8 : 1));
      clap(step(4), .85);
      for (let s = 0; s < 8; s++) hat(step(s), s % 4 === 2 ? .8 : s % 2 ? .22 : .5, odd && s === 6, s % 2 ? -.3 : .2);
      bass(step(0), c.bass, 2.7 * STEP); bass(step(odd ? 2 : 5), c.bass, (odd ? 3.4 : 1.7) * STEP, .8); bass(step(odd ? 6 : 7), c.bass + (odd ? 12 : 0), .9 * STEP, .65);
      STABS.forEach(([s, d]) => supersaw(step(s), [...c.notes, c.notes[0] + 12], d * STEP, { cut: kind === 'drop' ? 4600 : 6200, g: .9, attack: .012, wetness: .35 }));
      HOOK[b % 8].forEach(([s, m], k, a) => { bell(step(s), m, 1.05, { pan: k % 2 ? .12 : -.12 }); synthLead(step(s), m, Math.min(((a[k + 1]?.[0] ?? 8) - s) * .85, 2.4) * STEP, kind === 'drop' ? .6 : .9); });
    }
    if (kind === 'verse') {
      [[0, 7], [2]][odd].forEach(s => kick(step(s), .75)); snap(step(4), 1.2);
      for (let s = 0; s < 8; s += 2) hat(step(s), s % 4 === 2 ? .6 : .35);
      bass(step(0), c.bass, 2.6 * STEP, .85); bass(step(odd ? 2 : 5), c.bass, 1.8 * STEP, .7);
      [2, 6].forEach(s => supersaw(step(s), c.notes, 1.5 * STEP, { cut: 2800, g: .8, attack: .01, wetness: .4 }));
      VERSE[b % 4].forEach(([s, m]) => bell(step(s), m, 1.2, { bright: 1.2 }));
      [1, 3, 5, 7].forEach((s, k) => bell(step(s), c.notes[k] + 12, .28, { pan: k % 2 ? .5 : -.5 }));
    }
    if (kind === 'intro') { // melody and chords first, the beat arrives unit by unit
      supersaw(t, c.notes, BAR * .97, { cut: 1300 + 500 * b, g: .6, attack: .05, wetness: .5 });
      bass(t, c.bass, BAR * .95, .5); snap(step(4), b ? .9 : .6);
      HOOK[b].forEach(([s, m]) => bell(step(s), m, 1.3));
      if (b) { kick(step(0), .6); [2, 6].forEach(s => hat(step(s), .45)); }
    }
    if (kind === 'break' || kind === 'build') {
      supersaw(t, c.notes, BAR * .97, { cut: kind === 'build' ? 1700 + 1000 * b : 1400 + 400 * b, g: .8, attack: .06, wetness: .5 });
      bass(t, c.bass, BAR * .95, .55); snap(step(4), .9);
      if (kind === 'build') { kick(step(0), .65); [2, 6].forEach(s => hat(step(s), .5)); HOOK[4 + b].forEach(([s, m]) => bell(step(s), m, 1.15)); }
      else [0, 2, 4, 6].forEach((s, k) => bell(step(s), c.notes[[0, 2, 3, 1][k]] + 12, 1, { pan: k % 2 ? .3 : -.3 }));
    }
    if (last && !fill && (kind === 'intro' || kind === 'break')) { riser(t, BAR, .5); clap(step(6), .35); clap(step(7), .5); }
  }
  if (fill) {
    const t = t0 + whole * BAR;
    if (kind === 'outro') { // one beat of A, then the final D chord rings out
      kick(t, .9); bass(t, 33, 3.6 * STEP, .9); clap(t + 2 * STEP, .5); clap(t + 3 * STEP, .6);
      supersaw(t, [57, 61, 64, 69, 73], 3.6 * STEP, { cut: 5600, attack: .012, wetness: .35 });
      [[0, 81], [2, 83], [3, 85]].forEach(([s, m]) => { bell(t + s * STEP, m, 1.1); synthLead(t + s * STEP, m, .9 * STEP, .8); });
      const e = t + 4 * STEP;
      kick(e); clap(e, .7); crash(e, 1); bass(e, 38, 1.6, .9); supersaw(e, [50, 57, 62, 66, 69, 74], 1.3, { cut: 5200, attack: .012, wetness: .6 });
      [86, 78, 74].forEach((m, k) => bell(e + k * .03, m, 1.1));
    } else {
      const c = CHORDS[1]; riser(t - (kind === 'build' ? BAR : 0), BAR * (kind === 'build' ? 1.5 : .5), kind === 'build' ? .8 : .45);
      kick(t, .7); clap(t + 2 * STEP, .4); clap(t + 3 * STEP, .6); bass(t, c.bass, 3.5 * STEP, .75);
      supersaw(t, c.notes, 3.5 * STEP, { cut: 3200, g: .8, attack: .012, wetness: .4 });
      [[0, 76], [2, 78], [3, 81]].forEach(([s, m]) => bell(t + s * STEP, m, 1));
    }
  }
}

// ---- mix -----------------------------------------------------------------------------
// Everything but the drums ducks under the kick: the bounce of the genre.
const duck = new Float32Array(N).fill(1);
for (const k of kicks) play(k, .45, (i, s) => { duck[i] = Math.min(duck[i], 1 - .6 * Math.exp(-s * 8) * Math.min(1, s / .004) * (1 - s / .45)); });

// Ping-pong echo, three steps apart.
const D = Math.round(3 * STEP * SR);
for (let i = D; i < N; i++) { const l = echo[0][i - D], r = echo[1][i - D]; lead[0][i] += r; lead[1][i] += l; echo[0][i] += r * .38; echo[1][i] += l * .38; }

// Freeverb-style room on the wet bus.
const verb = wet.map((x, c) => {
  const hp = new Svf().set(320, .7), y = new Float32Array(N), src = Float32Array.from(x, v => hp.run(v).h);
  for (const d of [1214, 1293, 1390, 1476, 1548, 1623, 1695, 1760]) {
    const b = new Float32Array(d + c * 25); let j = 0, lp = 0;
    for (let i = 0; i < N; i++) { const o = b[j]; lp = o * .75 + lp * .25; b[j] = src[i] + lp * .82; y[i] += o; if (++j === b.length) j = 0; }
  }
  for (const d of [605, 480, 371, 245]) {
    const b = new Float32Array(d + c * 25); let j = 0;
    for (let i = 0; i < N; i++) { const o = b[j], v = y[i]; b[j] = v + o * .5; y[i] = o - v; if (++j === b.length) j = 0; }
  }
  return y;
});

const GAIN = { drums: .58, low: .32, chords: 1.15, lead: 1.35, fx: .8, verb: .07 };
const mix = [0, 1].map(c => {
  const o = new Float32Array(N), hp = new Svf().set(32, .7), air = new Svf().set(3200, .6);
  for (let i = 0; i < N; i++) {
    const d = duck[i], soft = .4 + .6 * d;
    const v = drums[c][i] * GAIN.drums + low[c][i] * GAIN.low * d + chords[c][i] * GAIN.chords * d + lead[c][i] * GAIN.lead * soft + fx[c][i] * GAIN.fx + verb[c][i] * GAIN.verb * soft;
    const x = hp.run(v).h, bright = x + .9 * air.run(x).h; // a treble shelf: most people hear this on a phone speaker
    const tail = Math.min(1, (N - i) / (SR * .9));
    o[i] = Math.tanh(bright) * tail;
  }
  return o;
});

export function writeMusic(file) {
  const out = Buffer.alloc(44 + N * 4);
  out.write('RIFF', 0); out.writeUInt32LE(36 + N * 4, 4); out.write('WAVEfmt ', 8); out.writeUInt32LE(16, 16); out.writeUInt16LE(1, 20); out.writeUInt16LE(2, 22);
  out.writeUInt32LE(SR, 24); out.writeUInt32LE(SR * 4, 28); out.writeUInt16LE(4, 32); out.writeUInt16LE(16, 34); out.write('data', 36); out.writeUInt32LE(N * 4, 40);
  for (let i = 0; i < N; i++) for (let c = 0; c < 2; c++) out.writeInt16LE(Math.round(Math.max(-1, Math.min(1, mix[c][i])) * 32000), 44 + i * 4 + c * 2);
  writeFileSync(file, out);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  writeMusic(process.argv[2] ?? 'music.wav');
  // Level of each part in the first drop, to balance the mix without hearing it.
  const a = 4.5 * SR, b = 18 * SR, db = x => (10 * Math.log10(x.slice(a, b).reduce((s, v) => s + v * v, 0) / (b - a))).toFixed(1);
  const ducked = (x, g) => Float32Array.from(x, (v, i) => v * g * duck[i]);
  console.log('RMS dB in the drop:', { drums: db(drums[0].map(v => v * GAIN.drums)), bass: db(ducked(low[0], GAIN.low)), chords: db(ducked(chords[0], GAIN.chords)), lead: db(lead[0].map(v => v * GAIN.lead)), fx: db(fx[0].map(v => v * GAIN.fx)), verb: db(verb[0].map(v => v * GAIN.verb)), mix: db(mix[0]) });
}
