// Everything on screen is computed from one number, the time in seconds.
// Cuts sit on the music's grid: game.ogg is 24 bars in 36 s, so 0.75 s = half a bar.

const C = {
  indigo: '#4C5FE0', indigoDeep: '#3546B8', teal: '#16A38F', tealDeep: '#0E8071',
  amber: '#F5A524', amberDeep: '#C97F0C', coral: '#EF4B3C', coralDeep: '#C22E22',
  ink: '#1E1B2E', white: '#FFFFFF', onAmber: '#3A2606', sky1: '#FFE2B6', sky2: '#FCCDAE',
};
const key = (ch, color, fg = '#fff') => `<span class="key" style="background:${color};color:${fg}">${ch}</span>`;

// cam: [time in scene, focus x, focus y (786x1704 screen), zoom, screen y of the focus, tilt°]
// shots: [time in scene, image, 'cut' | 'push']   marks: [from, to, x, y, w, h]   taps: [time, x, y]
// sfx: [time in scene, file in client/assets/audio/sfx, gain dB]
const SCENES = [
  { id: 'hook', len: 4.5, bg: C.amber, still: 3.4,
    sfx: [[.25, 'tile_land', -11], [.55, 'tile_land', -11], [.85, 'tile_land', -11], [1.15, 'tile_land', -11], [1.45, 'tile_land', -11], [1.95, 'accepted', -12]] },
  { id: 'list', len: 4.5, bg: C.teal, still: 1.4,
    cap: 'یه اتاق باز پیدا کن،<br>بپر تو!',
    shots: [[0, 'list_rooms'], [2.85, 'waiting_guest', 'push']],
    cam: [[0, 393, 640, .98, 1240, -3], [1.6, 393, 700, 1, 1240, -1], [2.2, 393, 330, 1.2, 950, 0], [2.8, 393, 330, 1.22, 950, 0], [3.4, 393, 880, 1.06, 1230, 1], [4.5, 393, 880, 1.11, 1230, 1]],
    marks: [[.6, 1.6, 34, 494, 718, 206]], taps: [[2.5, 393, 210]], sfx: [[2.5, 'tap', -8]] },
  { id: 'private', len: 4.5, bg: C.indigo, still: 2.3,
    cap: 'اتاق خصوصی بساز،<br>کدش رو بفرست!',
    shots: [[0, 'waiting_host']],
    cam: [[0, 393, 860, 1, 1260, 3], [.7, 393, 860, 1.02, 1260, 2], [1.4, 393, 915, 1.27, 1210, 0], [3.3, 393, 915, 1.31, 1210, 0], [3.8, 480, 900, 1.36, 1210, -2], [4.5, 480, 900, 1.38, 1210, -2]],
    marks: [[1.35, 2.75, 196, 756, 394, 316], [3.6, 4.4, 632, 862, 118, 136]], taps: [[3.05, 393, 932]], sfx: [[3.05, 'tap', -8]] },
  { id: 'table', len: 4.5, bg: C.coral, still: 3.6,
    cap: 'با حرف آخر کلمهٔ قبلی،<br>کلمه بگو!',
    shots: [[0, 'waiting_full'], [1.2, 'table_race_6_theirs', 'cut'], [2.25, 'table_race_6_mine', 'cut']],
    cam: [[0, 393, 860, 1, 1240, -2], [1.15, 393, 860, 1.05, 1240, -1], [1.35, 393, 640, 1.1, 1200, 0], [2.2, 393, 640, 1.13, 1200, 0], [2.75, 393, 715, 1.6, 1210, 0], [4.5, 393, 715, 1.68, 1210, 0]],
    marks: [[2.55, 3.2, 298, 642, 190, 94], [3.15, 4.4, 326, 738, 134, 138]], sfx: [[1.2, 'match_found', -12], [3.15, 'accepted', -12]] },
  { id: 'race', len: 5.25, bg: C.indigo, still: 3.8,
    pill: ['تعدادی', C.indigo], cap: 'هر کی زودتر حروفش رو<br>تموم کنه، برنده‌ست!',
    shots: [[0, 'table_race_4_mine']],
    cam: [[0, 393, 640, 1.1, 1230, 2], [2.4, 393, 640, 1.17, 1230, 0], [3.1, 600, 690, 1.6, 1210, 0], [5.25, 600, 690, 1.68, 1210, 0]],
    marks: [[.6, 1.15, 322, 224, 142, 90], [1.1, 1.65, 22, 670, 142, 90], [1.6, 2.15, 322, 970, 142, 94], [2.1, 5.1, 622, 670, 142, 90]],
    sfx: [[.6, 'tick', -6], [1.1, 'tick', -6], [1.6, 'tick', -6], [2.1, 'accepted', -12]] },
  { id: 'elimination', len: 4.5, bg: C.coral, still: 3.2,
    pill: ['حذفی', C.coral], cap: 'وقتت تموم شه،<br>حذف می‌شی!',
    shots: [[0, 'table_elimination_5_theirs'], [2.25, 'table_eliminated_seat', 'cut']],
    cam: [[0, 260, 250, 1.3, 960, -2], [2.2, 220, 200, 1.6, 960, 0], [2.55, 345, 610, 1.32, 1220, 0], [4.5, 345, 610, 1.4, 1220, 0]],
    marks: [[.5, 2.1, 22, 10, 132, 138], [2.75, 4.35, 280, 838, 228, 64]], shake: 2.25,
    sfx: [[.75, 'tick', -6], [1.25, 'tick', -6], [1.75, 'tick', -6], [2.25, 'timeout', -12]] },
  { id: 'choose', len: 6, bg: C.teal, still: 4.65,
    cap: `کلمه‌ت به ${key('ک', C.teal)} تموم شه،<br>خودت می‌گی نوبت کیه!`,
    shots: [[0, 'table_rule_lit'], [3, 'table_choose_mine', 'cut']],
    cam: [[0, 460, 1110, 1.42, 1240, 2], [1.5, 460, 1110, 1.48, 1240, 0], [2, 330, 260, 1.36, 900, 0], [2.95, 330, 260, 1.4, 900, 0], [3.4, 393, 610, 1.12, 1240, 0], [6, 393, 610, 1.2, 1240, 0]],
    marks: [[.5, 1.45, 500, 1098, 128, 76], [1.9, 2.9, 98, 146, 214, 84]], taps: [[4.8, 585, 348]],
    sfx: [[1.9, 'accepted', -14], [3, 'hint', -11], [4.8, 'tap', -8]] },
  { id: 'reverse', len: 3.75, bg: C.indigo, still: 2.2,
    cap: `به ${key('ق', C.indigo)} تموم شه،<br>جهت بازی می‌چرخه!`,
    shots: [[0, 'table_race_4_theirs'], [1.1, 'table_reverse_mid', 'cut']],
    cam: [[0, 393, 640, 1.14, 1240, 4], [1.05, 393, 640, 1.18, 1240, 7], [1.65, 393, 640, 1.26, 1240, -5], [3.75, 393, 640, 1.33, 1240, 0]],
    marks: [[2, 3.6, 268, 806, 250, 56]], sfx: [[1.1, 'toggle', -5]] },
  { id: 'skip', len: 3.75, bg: C.coral, still: 2.2,
    cap: `به ${key('ش', C.coral)} تموم شه،<br>نفر بعدی می‌پره!`,
    shots: [[0, 'table_skip_penalty']],
    cam: [[0, 393, 600, 1.1, 1230, -3], [.8, 393, 600, 1.36, 1270, 0], [3.75, 393, 600, 1.44, 1270, 0]],
    marks: [[.7, 1.5, 356, 362, 74, 40], [1.45, 3.6, 260, 806, 266, 54]], sfx: [[.7, 'toggle', -5]] },
  { id: 'penalty', len: 3.75, bg: C.amber, still: 2, keepPhone: true,
    cap: `به ${key('ف', C.amber, C.onAmber)} تموم شه،<br>۵ تا جریمه برای بعدی!`,
    shots: [[0, 'table_skip_penalty']],
    cam: [[0, 393, 600, 1.44, 1270, 0], [.75, 640, 660, 1.86, 1230, 0], [3.75, 640, 660, 1.98, 1230, 0]],
    marks: [[.7, 3.6, 706, 586, 68, 48]], sfx: [[.7, 'shield', -12]] },
  { id: 'letters', len: 5.25, bg: C.indigo, still: 3.6, size: 66,
    cap: 'البته سازندهٔ اتاق می‌تونه<br>حرف‌های دلخواه خودش رو بذاره!',
    shots: [[0, 'create_rules']],
    cam: [[0, 393, 850, 1, 1250, 3], [.8, 393, 900, 1.04, 1230, 1], [2.1, 393, 960, 1.12, 1180, 0], [2.7, 393, 1000, 1.3, 1160, 0], [5.25, 393, 1000, 1.36, 1160, 0]],
    marks: [[.7, 1.2, 634, 774, 72, 74], [1.15, 1.65, 634, 898, 72, 74], [1.6, 2.1, 634, 1122, 72, 74], [2.4, 5.1, 84, 996, 618, 74]],
    sfx: [[.7, 'tile_land', -11], [1.15, 'tile_land', -11], [1.6, 'tile_land', -11], [2.4, 'hint', -12]] },
  { id: 'win', len: 3, bg: C.teal, still: 1.9,
    cap: 'نوبت توئه که ببری!', size: 96,
    shots: [[0, 'result_first']],
    cam: [[0, 393, 340, 1.5, 1130, 4], [.7, 393, 340, 1.42, 1130, 0], [1.5, 393, 560, 1.14, 1210, 0], [3, 393, 560, 1.09, 1200, 0]],
    sfx: [[.05, 'win', -10]] },
  { id: 'end', len: 4.5, bg: C.sky1, rays: 'rgba(245,165,36,.3)', still: 2.6,
    sfx: [[.85, 'claim', -13]] },
];
SCENES.reduce((at, s) => { s.at = at; return s.end = at + s.len; }, 0);
const DURATION = SCENES[SCENES.length - 1].end;

// ---- maths -----------------------------------------------------------------
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const lerp = (a, b, k) => a + (b - a) * k;
const prog = (t, a, b) => clamp((t - a) / (b - a));
const inOut = k => (k < .5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2);
const out = k => 1 - Math.pow(1 - k, 3);
const back = k => (k <= 0 ? 0 : k >= 1 ? 1 : 1 + 2.4 * Math.pow(k - 1, 3) + 1.4 * Math.pow(k - 1, 2));
const rand = n => { const x = Math.sin(n * 127.1 + 11.7) * 43758.5453; return x - Math.floor(x); };

// ---- DOM helpers -----------------------------------------------------------
const stage = document.getElementById('stage');
const el = (parent, cls, html = '', style = '') => {
  const d = document.createElement('div');
  d.className = cls; d.innerHTML = html; d.style.cssText = style;
  parent.appendChild(d);
  return d;
};
const show = (node, on) => { const v = on ? 'inherit' : 'hidden'; if (node.style.visibility !== v) node.style.visibility = v; };
// The glossy fill of the game's buttons (white 30 % over the top half).
const gloss = c => `linear-gradient(to bottom, rgba(255,255,255,.28), rgba(255,255,255,0) 55%), ${c}`;

const MASCOT = `<svg viewBox="-4 -6 138 160" width="100%" height="100%" style="overflow:visible">
  <g fill="none" stroke-linecap="round" stroke-linejoin="round">
    <g stroke="#1E1B2E" stroke-width="9"><path d="M52 124L49 141M78 124L81 141M65 42V23M24 84Q10 70 12 53M106 84Q120 70 118 53"/></g>
    <g stroke="#C97F0C" stroke-width="4"><path d="M52 124L49 141M78 124L81 141M65 42V23M24 84Q10 70 12 53M106 84Q120 70 118 53"/></g>
  </g>
  <g stroke="#1E1B2E" stroke-width="3">
    <ellipse cx="46" cy="143" rx="9.5" ry="5" fill="#C97F0C"/><ellipse cx="84" cy="143" rx="9.5" ry="5" fill="#C97F0C"/>
    <circle cx="65" cy="17" r="7" fill="#EF4B3C"/><circle cx="12" cy="48" r="7" fill="#F5A524"/><circle cx="118" cy="48" r="7" fill="#F5A524"/>
  </g>
  <rect x="18" y="43" width="94" height="92" rx="25" fill="#1E1B2E"/><rect x="21" y="46" width="88" height="86" rx="22" fill="#C97F0C"/>
  <defs><linearGradient id="mg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F8C066"/><stop offset=".55" stop-color="#F5A524"/></linearGradient></defs>
  <rect x="22.5" y="41.5" width="85" height="83" rx="20.5" fill="url(#mg)" stroke="#1E1B2E" stroke-width="3"/>
  <path d="M43 74Q50 62 57 74M73 74Q80 62 87 74" fill="none" stroke="#1E1B2E" stroke-width="5" stroke-linecap="round"/>
  <ellipse cx="34" cy="90" rx="8" ry="4.5" fill="#EF4B3C" opacity=".75"/><ellipse cx="96" cy="90" rx="8" ry="4.5" fill="#EF4B3C" opacity=".75"/>
  <path d="M50 86H80Q80 108 65 108Q50 108 50 86Z" fill="#1E1B2E" stroke="#1E1B2E" stroke-width="2" stroke-linejoin="round"/>
  <ellipse cx="65" cy="102" rx="8" ry="4" fill="#EF4B3C"/>
</svg>`;
// Same hop as ZMascot's happy loop, pivoting on the feet.
const hop = t => {
  const p = (t % .75) / .75, k = p < .45 ? out(p / .45) : p < .9 ? 1 - Math.pow((p - .45) / .45, 2) : 0;
  return `translateY(${-34 * k}px) scale(${lerp(1.06, .96, k)}, ${lerp(.92, 1.06, k)})`;
};

// ---- background: one layer per scene, wiped in by a growing circle -----------
const LETTERS = 'زنجیرکلمهشقبتدس';
const bgs = SCENES.map((s, i) => {
  const b = el(stage, 'full', '', `background:${s.bg}`);
  const rays = el(b, 'abs', '', 'width:3200px;height:3200px;left:-1060px;top:-460px;border-radius:50%;' +
    `background:repeating-conic-gradient(${s.rays || 'rgba(255,255,255,.13)'} 0 10deg, transparent 10deg 20deg)`);
  const letters = Array.from({ length: 11 }, (_, n) => {
    const r = k => rand(i * 31 + n * 7 + k);
    const size = 90 + r(1) * 130;
    return { x: -40 + r(2) * 1060, y: 1920 * (n + r(3) * .8) / 11, d: 18 + r(4) * 40, p: r(5) * 6, a: -24 + r(6) * 48,
      n: el(b, 'abs', LETTERS[Math.floor(r(7) * LETTERS.length)], `font-size:${size}px;line-height:1.3;font-weight:900;color:rgba(30,27,46,.13)`) };
  });
  return { b, rays, letters };
});

// ---- phones ------------------------------------------------------------------
const phones = SCENES.map(s => {
  if (!s.shots) return null;
  const p = el(stage, 'phone', '<div class="case"></div>');
  const screen = el(p, 'screen');
  const imgs = s.shots.map(([, name]) => {
    const im = new Image(); im.src = `screens/${name}.png`; screen.appendChild(im); return im;
  });
  const marks = (s.marks || []).map(([, , x, y, w, h]) =>
    el(p, 'mark', '', `left:${x - 12}px;top:${y - 12}px;width:${w + 24}px;height:${h + 24}px`));
  const taps = (s.taps || []).map(([, x, y]) => el(p, 'tap', '', `left:${x}px;top:${y}px`));
  return { p, imgs, marks, taps };
});

// ---- confetti (win) ------------------------------------------------------------
const confetti = el(stage, 'full');
const bits = Array.from({ length: 46 }, (_, n) => {
  const c = [C.amber, C.coral, C.indigo, C.white][n % 4], w = 26 + rand(n) * 22;
  return { x: rand(n + 60) * 1080, v: 620 + rand(n + 120) * 620, d: rand(n + 180) * .5, r: rand(n + 240) * 360, s: 200 + rand(n + 300) * 400,
    n: el(confetti, 'abs', '', `width:${w}px;height:${w * .62}px;background:${c};border:5px solid ${C.ink};border-radius:8px`) };
});

// ---- captions --------------------------------------------------------------------
const caps = SCENES.map(s => {
  if (!s.cap) return null;
  const c = el(stage, 'cap', `<div class="card${s.pill ? ' piled' : ''}"${s.size ? ` style="font-size:${s.size}px"` : ''}>${s.pill ? `<div class="pill" style="background:${s.pill[1]}">${s.pill[0]}</div>` : ''}${s.cap}</div>`);
  return c;
});

// ---- hook ------------------------------------------------------------------------
// Outlined text like the app's ZStrokedText (SVG, because only it has round joins). parts: [text, colour]
const sticker = (parent, parts, top, size, stroke = 34) => {
  const y = size * 1.12, text = (inner, attrs) =>
    `<text x="540" y="${y}" text-anchor="middle" direction="rtl" font-family="Vazirmatn" font-weight="900" font-size="${size}" ${attrs}>${inner}</text>`;
  return el(parent, 'abs', `<svg width="1080" height="${size * 1.7}" style="display:block;overflow:visible">` +
    text(parts.map(p => p[0]).join(''), `fill="${C.ink}" stroke="${C.ink}" stroke-width="${stroke}" stroke-linejoin="round"`) +
    text(parts.map(([s, c]) => `<tspan fill="${c}">${s}</tspan>`).join(''), '') + '</svg>',
    `top:${top}px;width:1080px;height:${size * 1.7}px`);
};const hook = el(stage, 'full');
const hookT1 = sticker(hook, [['کلمه‌بازی،', C.white]], 262, 128);
const hookT2 = sticker(hook, [['این دفعه دسته‌جمعی!', C.white]], 430, 104);
const RING = { x: 540, y: 1105, r: 325 };
const ringSvg = el(hook, 'full', `<svg width="1080" height="1920"><circle cx="${RING.x}" cy="${RING.y}" r="${RING.r}" fill="rgba(255,255,255,.22)" stroke="${C.ink}" stroke-width="10" stroke-linecap="round" stroke-dasharray="34 27.1"/></svg>`,
  `transform-origin:${RING.x}px ${RING.y}px`);
const SEATS = [['آ', C.indigo], ['س', C.coral], ['ا', C.teal], ['م', C.indigo], ['ک', C.coral], ['ن', C.teal]];
const seats = SEATS.map(([ch, c], i) => {
  const a = (90 + i * 60) * Math.PI / 180;
  return el(hook, 'seat', `<span style="margin-top:-8px">${ch}</span>`,
    `background:${gloss(c)};left:${RING.x + RING.r * Math.cos(a)}px;top:${RING.y + RING.r * Math.sin(a)}px`);
});
const hookMascot = el(hook, 'abs', MASCOT, 'left:395px;top:915px;width:290px;height:336px;transform-origin:50% 96%');
const hookPill = el(hook, 'btn', '۳ تا ۶ نفر', `left:340px;top:1506px;width:400px;font-size:72px;line-height:1.5;padding-bottom:6px;background:${C.white};color:${C.ink};box-shadow:0 14px 0 0 ${C.ink}`);

// ---- end card -----------------------------------------------------------------------
const end = el(stage, 'full');
const WORD = [['ز', C.indigo], ['ن', C.teal], ['ج', C.amber], ['ی', C.coral], ['ر', C.indigo]];
const endMascot = el(end, 'abs', MASCOT, 'left:390px;top:262px;width:300px;height:348px;transform-origin:50% 96%');
const endWord = sticker(end, WORD, 572, 290, 46);
const endLine = el(end, 'cap', `<div class="card" style="font-size:88px">اتاق گروهی اومد!</div>`, 'top:1010px;height:220px');
const endBtn = el(end, 'btn', 'آخرین نسخه رو<br>از بازار نصب کن', `left:130px;top:1300px;width:820px;font-size:88px;line-height:1.4;padding:20px 0 36px;background:${gloss(C.teal)};box-shadow:0 22px 0 0 ${C.tealDeep}, 0 22px 0 10px ${C.ink}`);

// ---- one frame -----------------------------------------------------------------------
const WIPE = .3; // seconds around a cut
function camera(s, u) {
  const k = s.cam;
  if (u <= k[0][0]) return k[0];
  for (let i = 1; i < k.length; i++) if (u <= k[i][0]) {
    const e = inOut(prog(u, k[i - 1][0], k[i][0]));
    return k[i].map((v, j) => lerp(k[i - 1][j], v, e));
  }
  return k[k.length - 1];
}

function seek(t) {
  t = clamp(t, 0, DURATION - 1e-4);
  SCENES.forEach((s, i) => {
    const u = t - s.at, next = SCENES[i + 1];
    // Background: visible from its wipe until the next wipe has covered it.
    const bg = bgs[i], bgOn = u > -WIPE / 2 && t < s.end + WIPE;
    show(bg.b, bgOn);
    if (bgOn) {
      const k = i === 0 ? 1 : inOut(prog(u, -WIPE / 2, WIPE));
      bg.b.style.clipPath = k < 1 ? `circle(${k * 1500}px at 540px 1200px)` : 'none';
      bg.rays.style.transform = `rotate(${t * 7}deg)`;
      for (const l of bg.letters) l.n.style.transform =
        `translate(${l.x}px, ${l.y + Math.sin(t * .9 + l.p) * l.d}px) rotate(${l.a + Math.sin(t * .6 + l.p) * 5}deg)`;
    }

    // Phone: thrown in from one side, out to the other. `keepPhone` continues the one before.
    const ph = phones[i];
    if (ph) {
      const from = s.keepPhone ? 0 : -.1, to = s.end + (next && next.keepPhone ? 0 : .2);
      const on = u >= from && t < to;
      show(ph.p, on);
      if (on) {
        const [, fx, fy, z, sy, tilt] = camera(s, u);
        const inK = s.keepPhone ? 1 : out(prog(u, -.1, .38)), outK = next && next.keepPhone ? 0 : Math.pow(prog(t, s.end - .16, s.end + .2), 2);
        const dir = i % 2 ? 1 : -1;
        let x = 540 + dir * 1250 * (1 - inK) - dir * 1350 * outK, y = sy;
        if (s.shake && u > s.shake && u < s.shake + .45) {
          const a = 26 * (1 - prog(u, s.shake, s.shake + .45));
          x += a * Math.sin((u - s.shake) * 62);
        }
        const breathe = Math.sin(t * 1.4) * 6;
        ph.p.style.transform = `translate(${x}px, ${y + breathe}px) rotate(${tilt + dir * 14 * (1 - inK) - dir * 12 * outK}deg) scale(${z}) translate(${-fx}px, ${-fy}px)`;
        ph.imgs.forEach((im, n) => {
          const [at, , how] = s.shots[n], nxt = s.shots[n + 1];
          const k = n === 0 ? 1 : how === 'push' ? inOut(prog(u, at, at + .34)) : prog(u, at, at + .05);
          show(im, k > 0 && !(nxt && u > nxt[0] + .4));
          im.style.transform = how === 'push' ? `translateX(${-786 * (1 - k)}px)` : 'none';
          im.style.opacity = how === 'push' ? 1 : k;
        });
        ph.marks.forEach((m, n) => {
          const [a, b] = s.marks[n], k = back(prog(u, a, a + .28)) * (1 - prog(u, b - .12, b));
          show(m, u > a && u < b);
          m.style.opacity = clamp(k * 1.4);
          m.style.transform = `scale(${lerp(1.5, 1, k) + .035 * Math.sin((u - a) * 8.4)})`;
        });
        ph.taps.forEach((m, n) => {
          const a = s.taps[n][0], k = prog(u, a - .22, a), r = prog(u, a, a + .4);
          show(m, u > a - .22 && r < 1);
          m.style.opacity = r > 0 ? 1 - r : k;
          m.style.transform = `scale(${r > 0 ? lerp(.7, 1.9, out(r)) : lerp(1.7, .7, out(k))})`;
        });
      } else [...ph.imgs, ...ph.marks, ...ph.taps].forEach(n => show(n, false));
    }

    const cap = caps[i];
    if (cap) {
      const on = u > 0 && t < s.end;
      show(cap, on);
      if (on) {
        const k = back(prog(u, 0, .34)), o = prog(t, s.end - .12, s.end);
        cap.style.opacity = clamp(u / .1) * (1 - o);
        cap.style.transform = `translateY(${-70 * o}px) rotate(${lerp(-5, 0, k)}deg) scale(${lerp(.7, 1, k)})`;
      }
    }
  });

  // Hook. The first frame already has the headline and half of the ring.
  const h = SCENES[0], ho = prog(t, h.end - .14, h.end + .08);
  show(hook, ho < 1);
  if (ho < 1) {
    const pop = a => back(prog(t, a, a + .3));
    hook.style.transform = `scale(${1 + .5 * ho * ho})`; hook.style.opacity = 1 - ho;
    hookT1.style.transform = `scale(${lerp(.86, 1, pop(-.1))}) rotate(-2deg)`;
    const t2 = pop(.45);
    show(hookT2, t > .45); hookT2.style.transform = `scale(${lerp(.4, 1, t2)}) rotate(${lerp(6, -2, t2)}deg)`;
    ringSvg.style.transform = `rotate(${t * 22}deg)`;
    // From 2.25 s the turn runs round the table, one seat every 0.375 s.
    const turn = i => { const p = (t - 2.25) / .375 - i; return p > 0 && p < 1.4 ? Math.sin(p / 1.4 * Math.PI) : 0; };
    seats.forEach((n, i) => {
      const a = -.35 + i * .3, k = pop(a);
      show(n, t > a); n.style.transform = `scale(${k * (1 + .22 * turn(i))})`;
    });
    hookMascot.style.transform = hop(t);
    show(hookPill, t > 1.9); hookPill.style.transform = `scale(${pop(1.9)})`;
  }

  // Win confetti.
  const w = SCENES.find(s => s.id === 'win'), wu = t - w.at;
  show(confetti, wu > .1 && t < w.end + .15);
  if (wu > .1) for (const b of bits) {
    const y = (wu - .1 - b.d) * b.v;
    show(b.n, y > 0 && wu > .1 && t < w.end + .15);
    b.n.style.transform = `translate(${b.x + Math.sin(wu * 3 + b.r) * 40}px, ${y - 60}px) rotate(${b.r + b.s * wu}deg)`;
  }

  // End card.
  const e = SCENES[SCENES.length - 1], eu = t - e.at;
  show(end, eu > 0);
  if (eu > 0) {
    const pop = a => back(prog(eu, a, a + .34));
    show(endWord, true); endWord.style.transform = `scale(${lerp(.3, 1, pop(.02))}) rotate(${lerp(-10, -2, pop(.02))}deg)`;
    show(endMascot, eu > .2); endMascot.style.transform = `${hop(t)} scale(${pop(.2)})`;
    show(endLine, eu > .45); endLine.style.transform = `scale(${pop(.45)})`;
    const pulse = eu > 1.2 ? .03 * Math.max(0, Math.sin((eu - 1.2) * Math.PI / .75 * 2)) : 0;
    show(endBtn, eu > .75); endBtn.style.transform = `scale(${pop(.75) + pulse})`;
  } else [endWord, endMascot, endLine, endBtn].forEach(n => show(n, false));
}

window.seek = seek;
window.PROMO = { duration: DURATION, scenes: SCENES.map(({ id, at, end, still, sfx = [] }) => ({ id, at, end, still, sfx })) };
window.ready = Promise.all([
  ...['700', '800', '900'].map(w => document.fonts.load(`${w} 40px Vazirmatn`, 'زنجیر')),
  ...[...document.images].map(i => i.decode()),
]).then(() => { seek(0); return true; });

if (!location.hash.includes('capture')) window.ready.then(() => {
  stage.style.zoom = innerHeight / 1920;
  const t0 = performance.now();
  (function tick(now) { seek(((now - t0) / 1000) % DURATION); requestAnimationFrame(tick); })(t0);
});
