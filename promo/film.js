// The Pluck intro film. draw(t) paints any moment of it, so frames render in any order.
// Everything is cut to 120 BPM: one beat is 0.5 s. audio.py uses the same times.
const W = 1920, H = 1080, DURATION = 27;
const PLUM = '#2B0D26', INK = '#3A1230', CREAM = '#FFF3DC', AMBER = '#FFB020';
const RED = '#FF3B30', GREEN = '#34C759', BLUE = '#007AFF';
const PALETTE = ['#FF3B30', '#FF9500', '#FFCC00', '#34C759', '#007AFF', '#AF52DE', '#FF2D55', '#1C1C1E', '#FFFFFF'];
let c; // current 2D context

// ---- math -----------------------------------------------------------------
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const lerp = (a, b, k) => a + (b - a) * k;
const seg = (t, a, b) => clamp((t - a) / (b - a));
const out3 = x => 1 - (1 - x) ** 3;
const outX = x => (x >= 1 ? 1 : 1 - 2 ** (-10 * x));
const inOut = x => (x < .5 ? 4 * x ** 3 : 1 - (-2 * x + 2) ** 3 / 2);
const in3 = x => x ** 3;
const spring = (t, w = 22, d = 9) => (t <= 0 ? 0 : 1 - Math.exp(-d * t) * Math.cos(w * t));
const mix = (p, q, k) => [lerp(p[0], q[0], k), lerp(p[1], q[1], k)];

// ---- drawing helpers --------------------------------------------------------
const at = (x, y, s, r, fn) => { c.save(); c.translate(x, y); c.rotate(r); c.scale(s, s); fn(); c.restore(); };
const alpha = (a, fn) => { if (a <= 0) return; c.save(); c.globalAlpha *= a; fn(); c.restore(); };
function shadow(color, blur, dy) { // canvas shadows ignore the transform
  const m = c.getTransform(), k = Math.hypot(m.a, m.b);
  c.shadowColor = color; c.shadowBlur = blur * k; c.shadowOffsetY = dy * k;
}
const noShadow = () => { c.shadowColor = 'transparent'; };
function rr(x, y, w, h, r) { c.beginPath(); c.roundRect(x, y, w, h, Math.min(r, w / 2, h / 2)); }
function squircle(x, y, w, h, r) { // Apple's continuous corner
  r = Math.min(r, Math.min(w, h) / 3.06);
  const K = [1.528665, 1.08849296, .86840694, .63149379, .07491139, .37282383, .16905956].map(k => k * r);
  const [a, b, d, e, f, g, i] = K, X = x + w, Y = y + h;
  c.beginPath(); c.moveTo(x + a, y); c.lineTo(X - a, y);
  c.bezierCurveTo(X - b, y, X - d, y, X - e, y + f); c.bezierCurveTo(X - g, y + i, X - i, y + g, X - f, y + e); c.bezierCurveTo(X, y + d, X, y + b, X, y + a);
  c.lineTo(X, Y - a);
  c.bezierCurveTo(X, Y - b, X, Y - d, X - f, Y - e); c.bezierCurveTo(X - i, Y - g, X - g, Y - i, X - e, Y - f); c.bezierCurveTo(X - d, Y, X - b, Y, X - a, Y);
  c.lineTo(x + a, Y);
  c.bezierCurveTo(x + b, Y, x + d, Y, x + e, Y - f); c.bezierCurveTo(x + g, Y - i, x + i, Y - g, x + f, Y - e); c.bezierCurveTo(x, Y - d, x, Y - b, x, Y - a);
  c.lineTo(x, y + a);
  c.bezierCurveTo(x, y + b, x, y + d, x + f, y + e); c.bezierCurveTo(x + i, y + g, x + g, y + i, x + e, y + f); c.bezierCurveTo(x + d, y, x + b, y, x + a, y);
  c.closePath();
}
function vgrad(y0, y1, ...cols) { const g = c.createLinearGradient(0, y0, 0, y1); cols.forEach((k, i) => g.addColorStop(i / (cols.length - 1), k)); return g; }
function text(s, x, y, size, color, { face = 'Display', weight = 800, align = 'left', base = 'alphabetic', track = 0 } = {}) {
  c.font = `${weight} ${size}px ${face}`; c.letterSpacing = track + 'px'; c.textAlign = align; c.textBaseline = base; c.fillStyle = color; c.fillText(s, x, y);
}
function width(s, size, { face = 'Display', weight = 800, track = 0 } = {}) { c.font = `${weight} ${size}px ${face}`; c.letterSpacing = track + 'px'; return c.measureText(s).width; }
function line(pts, w, color, cap = 'round') { c.beginPath(); pts.forEach((p, i) => (i ? c.lineTo(...p) : c.moveTo(...p))); c.lineWidth = w; c.lineCap = cap; c.lineJoin = 'round'; c.strokeStyle = color; c.stroke(); }

const sunny = () => { c.fillStyle = vgrad(0, H, '#FFD84A', '#FFB020', '#FF7A2F'); c.fillRect(0, 0, W, H); };

// The dark hole left behind when something is plucked, with an inner shadow.
function hole(x, y, w, h, r) {
  const k = Math.max(w, h) / 378;
  c.save(); squircle(x, y, w, h, r); c.fillStyle = vgrad(y, y + h, INK, '#5A1E3C'); c.fill(); c.clip();
  shadow('rgba(20,0,15,.85)', 34 * k, 22 * k);
  squircle(x, y, w, h, r); c.rect(x - 4000, y - 4000, w + 8000, h + 8000); c.fillStyle = '#000'; c.fill('evenodd'); c.restore();
}
function creamTile(w, r, lift = 1) { // centred on the origin
  c.save(); shadow(`rgba(74,16,0,${.5 * lift})`, w * .13 * lift, w * .09 * lift);
  squircle(-w / 2, -w / 2, w, w, r); c.fillStyle = vgrad(-w / 2, w / 2, '#FFFFFF', '#FFF1D6'); c.fill(); c.restore();
}
// A plucked string: `hits` are [time, x, strength].
function string(t, y, hits, color, w = 6) {
  const pts = [];
  for (let x = -20; x <= W + 20; x += 12) {
    let d = 0;
    for (const [h, hx, amp] of hits) {
      const s = t - h; if (s < 0) continue;
      const front = clamp((s * 7000 - Math.abs(x - hx)) / 500), e = Math.exp(-s * 5.5);
      const u = x / W, shape = Math.sin(Math.PI * clamp(u)) ** .6;
      d += amp * e * front * shape * (Math.cos(s * 74) * Math.cos((x - hx) / 330) + .35 * Math.sin(s * 131 + x / 120));
    }
    pts.push([x, y + d]);
  }
  line(pts, w, color);
}
function keycap(label, x, y, s, press = 0, wide = 1) { // s = height; (x,y) = centre
  const w = s * wide, d = s * .11, dn = press * d * .85;
  c.save();
  shadow('rgba(20,0,15,.45)', s * .28, s * .12); squircle(x - w / 2, y - s / 2 + d, w, s, s * .24); c.fillStyle = '#C9B79C'; c.fill(); noShadow();
  squircle(x - w / 2, y - s / 2 + dn, w, s, s * .24); c.fillStyle = vgrad(y - s / 2, y + s / 2, '#FFFFFF', '#FFF1D6'); c.fill();
  text(label, x, y + dn + s * (label === '⌃' ? .13 : .02), s * (label.length > 1 ? .42 : .5), INK, { align: 'center', base: 'middle', weight: 700 });
  c.restore();
}
const tap = (t, at) => (t < at - .05 ? 0 : t < at ? (t - at + .05) / .05 : 1 - out3(seg(t, at + .06, at + .22)));

// ---- cursors ----------------------------------------------------------------
function arrowCursor(x, y, s) {
  at(x, y, s, 0, () => {
    c.beginPath(); [[0, 0], [0, 17], [3.9, 13.3], [6.4, 19.2], [9.1, 18], [6.6, 12.3], [12, 12.1]].forEach((p, i) => (i ? c.lineTo(...p) : c.moveTo(...p))); c.closePath();
    shadow('rgba(0,0,0,.4)', 4, 1.5); c.lineJoin = 'round'; c.lineWidth = 2.4; c.strokeStyle = '#fff'; c.stroke(); noShadow(); c.fillStyle = '#111'; c.fill();
  });
}
function crossCursor(x, y, s) {
  at(x, y, s, 0, () => { for (const [w, k] of [[3, '#fff'], [1.2, '#111']]) { line([[-9, 0], [9, 0]], w, k); line([[0, -9], [0, 9]], w, k); } });
}

// ---- demo desktop (points; the display is 1280 x 720) -------------------------
const DW = 1280, DH = 720, OX = 190, OY = 70;           // window offset
const SEL = { x: 256, y: 94, w: 480, h: 346 };           // in window space
const ui = { face: 'UI', weight: 400 };
function wallpaper() {
  const g = c.createLinearGradient(0, 0, DW, DH); g.addColorStop(0, '#FFC24A'); g.addColorStop(.45, '#FF7A3C'); g.addColorStop(.8, '#C43A5E'); g.addColorStop(1, '#6A1F52');
  c.fillStyle = g; c.fillRect(0, 0, DW, DH);
  [[1010, 560, 760, .30, '#5A1E3C'], [180, 700, 620, -.25, '#FFD84A'], [1130, 60, 420, .5, '#FF9A3D']].forEach(([x, y, w, r, k]) =>
    at(x, y, 1, r, () => alpha(.32, () => { squircle(-w / 2, -w / 2, w, w, w * .23); c.fillStyle = k; c.fill(); })));
}
function viewfinder(x, y, s, col) { // the menu bar icon, 18pt box
  at(x, y, s, 0, () => {
    for (const [a, b] of [[-1, -1], [1, -1], [1, 1], [-1, 1]]) { c.beginPath(); c.moveTo(a * 8, b * 4.2); c.lineTo(a * 8, b * 6); c.quadraticCurveTo(a * 8, b * 8, a * 6, b * 8); c.lineTo(a * 4.2, b * 8); c.lineWidth = 1.5; c.lineCap = 'round'; c.strokeStyle = col; c.stroke(); }
    c.fillStyle = col; rr(-5, -3, 10, 7, 1.6); c.fill(); rr(-2, -4.4, 4, 3, 1); c.fill();
    c.globalCompositeOperation = 'source-over'; c.beginPath(); c.arc(0, .5, 2.1, 0, 7); c.lineWidth = 1; c.strokeStyle = col === '#fff' ? 'rgba(60,18,48,.9)' : '#fff'; c.stroke();
  });
}
function menubar() {
  c.fillStyle = 'rgba(58,18,48,.34)'; c.fillRect(0, 0, DW, 26);
  text('Dashboard', 44, 17.5, 13, '#fff', { face: 'UI', weight: 700 });
  ['File', 'Edit', 'View', 'Window', 'Help'].forEach((s, i) => text(s, [126, 162, 200, 242, 304][i], 17.5, 13, '#fff', { face: 'UI', weight: 500 }));
  c.beginPath(); c.arc(24, 13, 5, 0, 7); c.fillStyle = '#fff'; c.fill();
  viewfinder(1130, 13, .82, '#fff'); text('Tue 9:41', 1264, 17.5, 13, '#fff', { face: 'UI', weight: 500, align: 'right' });
}
const BARS = [330, 305, 314, 282, 266, 194, 242];
function appWindow(grow = 1) {
  c.save(); shadow('rgba(30,0,20,.45)', 50, 22); rr(70, 40, 760, 490, 12); c.fillStyle = '#fff'; c.fill(); c.restore();
  c.save(); rr(70, 40, 760, 490, 12); c.clip();
  c.fillStyle = '#ECEDF3'; c.fillRect(70, 40, 760, 36); c.fillRect(70, 40, 156, 490);
  ['#FF5F57', '#FEBC2E', '#28C840'].forEach((k, i) => { c.beginPath(); c.arc(92 + i * 20, 58, 6, 0, 7); c.fillStyle = k; c.fill(); });
  text('Demo Dashboard', 468, 63, 13, '#3A3A40', { ...ui, align: 'center', weight: 500 });
  c.fillStyle = '#D6DBEC'; rr(82, 122, 132, 30, 7); c.fill();
  ['Overview', 'Signups', 'Revenue', 'Reports', 'Settings'].forEach((s, i) => text(s, 96, 108 + i * 36, 14, '#33333A', ui));
  text('Weekly signups', 276, 134, 24, '#2A2A30', { ...ui, weight: 500 }); text('Up 24% since last month', 276, 160, 14, '#77777F', ui);
  c.fillStyle = '#E6E6EA'; for (const y of [220, 280, 340, 400]) c.fillRect(276, y, 440, 1);
  BARS.forEach((y, i) => { const x = 290 + i * 60, h = (400 - y) * grow; c.fillStyle = i === 5 ? '#5865F2' : '#BBC1F6'; c.beginPath(); c.roundRect(x, 400 - h, 36, h, Math.min(5, h / 2)); c.fill(); text('W' + (i + 1), x + 17, 420, 12, '#77777F', { ...ui, align: 'center' }); });
  c.restore();
}
function desktop(grow) { wallpaper(); c.save(); c.translate(OX, OY); appWindow(grow); c.restore(); menubar(); }

// ---- annotations, each with its own progress, matching Pluck's renderer ---------
const HL = [[284, 155], [433, 155]], BOX = [582, 186, 52, 240], ARR = [[490, 212], [570, 226]], CHECK = [[468, 124], [476.5, 134.5], [498.5, 108]];
const LABEL = 'New record!';
const checkAt = k => (k < .32 ? mix(CHECK[0], CHECK[1], k / .32) : mix(CHECK[1], CHECK[2], (k - .32) / .68));
const DRAW = { hl: [8.08, 8.55], box: [9.05, 9.5], arr: [10.05, 10.4], txt: 11.125, chk: [13.05, 13.45] };
function annotations(t) {
  const h = inOut(seg(t, ...DRAW.hl)), b = inOut(seg(t, ...DRAW.box)), a = out3(seg(t, ...DRAW.arr)), k = inOut(seg(t, ...DRAW.chk));
  if (h > 0) alpha(.4, () => line([HL[0], mix(HL[0], HL[1], h)], 20, '#FFCC00'));
  if (b > 0) { c.lineJoin = 'miter'; c.lineWidth = 4; c.strokeStyle = RED; c.strokeRect(BOX[0], BOX[1], BOX[2] * b, BOX[3] * b); }
  if (a > .02) {
    const p = ARR[0], q = mix(ARR[0], ARR[1], a), L = Math.hypot(q[0] - p[0], q[1] - p[1]), u = [(q[0] - p[0]) / L, (q[1] - p[1]) / L], hl = Math.min(15.2, L * .9), m = [q[0] - u[0] * hl, q[1] - u[1] * hl];
    line([p, m], 4, RED); c.beginPath(); c.moveTo(...q); c.lineTo(m[0] - u[1] * 5.6, m[1] + u[0] * 5.6); c.lineTo(m[0] + u[1] * 5.6, m[1] - u[0] * 5.6); c.fillStyle = RED; c.fill();
  }
  const n = clamp(Math.floor((t - DRAW.txt) / .125 + 1.001), 0, LABEL.length), str = LABEL.slice(0, n), o = { ...ui, weight: 500 };
  if (n) text(str, 356, 218, 24, RED, o);
  if (t > 11 && t < 12.6 && (n < LABEL.length ? true : t % .5 < .25)) { const x = 357 + width(str, 24, o); c.fillStyle = RED; c.fillRect(x, 196, 1.2, 28); }
  if (k > 0) { const pts = [CHECK[0]]; for (let i = 1; i <= 24; i++) pts.push(checkAt(k * i / 24)); line(pts, 5, GREEN); }
}
function shot(t) { // the captured image, centred on the origin, in points
  c.save(); c.translate(-SEL.x - SEL.w / 2, -SEL.y - SEL.h / 2); c.beginPath(); c.rect(SEL.x, SEL.y, SEL.w, SEL.h); c.clip();
  c.fillStyle = '#fff'; c.fillRect(SEL.x, SEL.y, SEL.w, SEL.h); appWindow(1); annotations(t); c.restore();
}

// ---- Pluck's overlay chrome -----------------------------------------------------
function card(x, y, w, h) { c.save(); shadow('rgba(0,0,0,.35)', 14, 3); rr(x, y, w, h, 12); c.fillStyle = '#fff'; c.fill(); c.restore(); rr(x, y, w, h, 12); c.lineWidth = 1; c.strokeStyle = 'rgba(0,0,0,.14)'; c.stroke(); }
const ICONS = {
  pen: k => { line([[9, 23], [21, 11]], 2.4, k); line([[21, 11], [24, 8]], 3.4, k); line([[7.5, 24.5], [10, 22]], 3.2, k); line([[18.5, 8.5], [23.5, 13.5]], 1.6, k); },
  line: k => line([[8, 24], [24, 8]], 2.4, k),
  arrow: k => { line([[8, 24], [23, 9]], 2.4, k); line([[14, 9], [23, 9], [23, 18]], 2.4, k); },
  rect: k => line([[8, 9], [24, 9], [24, 23], [8, 23], [8, 9]], 2.4, k),
  hl: k => { line([[10, 21], [21, 10]], 6, k); line([[7.5, 24.5], [10, 21]], 2.6, k); },
  text: k => { line([[8, 9], [24, 9]], 2.6, k); line([[16, 9], [16, 24]], 2.6, k); },
  color: (k, sw) => { c.beginPath(); c.arc(16, 16, 9, 0, 7); c.fillStyle = '#3C3C43'; c.fill(); c.beginPath(); c.arc(16, 16, 7, 0, 7); c.fillStyle = sw; c.fill(); },
  undo: k => { c.beginPath(); c.arc(17, 18, 6.5, Math.PI, 0); c.lineWidth = 2.2; c.lineCap = 'round'; c.strokeStyle = k; c.stroke(); line([[15, 14], [10.5, 18], [12.5, 23.2]], 2.2, k); },
  copy: k => { line([[13, 20], [9, 20], [9, 8], [20, 8], [20, 12]], 2, k); line([[14, 12], [23, 12], [23, 24], [14, 24], [14, 12]], 2, k); },
  save: k => { line([[16, 8], [16, 19]], 2.4, k); line([[11, 15], [16, 20], [21, 15]], 2.4, k); line([[9, 20], [9, 24], [23, 24], [23, 20]], 2.1, k); },
  close: k => { line([[10, 10], [22, 22]], 2.4, k); line([[22, 10], [10, 22]], 2.4, k); },
};
function button(name, x, y, active, hover, sw) { if (active || hover) { rr(x, y, 32, 32, 7); c.fillStyle = active ? BLUE : 'rgba(0,0,0,.08)'; c.fill(); } at(x, y, 1, 0, () => ICONS[name](active ? '#fff' : '#1C1C1E', sw)); }
function pill(s, x, y, size = 11, r = 6, cx = false) { const o = { face: 'UI', weight: 500 }, w = width(s, size, o) + (size > 12 ? 32 : 16), h = size > 12 ? 30 : 28; if (cx) x -= w / 2; rr(x, y, w, h, r); c.fillStyle = 'rgba(24,24,27,.94)'; c.fill(); text(s, x + w / 2, y + h / 2 + .5, size, '#fff', { ...o, align: 'center', base: 'middle' }); }
function selection(x, y, w, h, badge = true, u = 1) {
  c.lineWidth = u; c.lineCap = 'butt'; c.setLineDash([]); c.strokeStyle = '#fff'; c.strokeRect(x, y, w, h); c.setLineDash([4 * u, 4 * u]); c.strokeStyle = '#1C1C1E'; c.strokeRect(x, y, w, h); c.setLineDash([]);
  if (badge) pill(`${Math.round(w)} × ${Math.round(h)}`, x, y - 34);
}
function handles(x, y, w, h, u = 1) { for (const i of [0, .5, 1]) for (const j of [0, .5, 1]) if (i !== .5 || j !== .5) { const a = x + w * i, b = y + h * j; c.fillStyle = '#1C1C1E'; c.fillRect(a - 5 * u, b - 5 * u, 10 * u, 10 * u); c.fillStyle = '#fff'; c.fillRect(a - 3.5 * u, b - 3.5 * u, 7 * u, 7 * u); } }
const TOOLS = ['pen', 'line', 'arrow', 'rect', 'hl', 'text', 'color', 'undo'];
function toolbars(x, y, tool, palette, colorIdx, pop, hoverCopy) {
  // x,y = top-right / bottom-right anchor of the selection, as in layout.blood
  alpha(clamp(pop * 2), () => {
    at(x + 30, y - 148, lerp(.6, 1, pop), 0, () => { card(-22, -148, 44, 296); TOOLS.forEach((n, i) => button(n, -16, -142 + i * 36, n === tool || (n === 'color' && palette > 0), false, PALETTE[colorIdx])); });
    at(x - 58, y + 30, lerp(.6, 1, pop), 0, () => { card(-58, -22, 116, 44);['copy', 'save', 'close'].forEach((n, i) => button(n, -52 + i * 36, -16, false, hoverCopy && !i)); });
  });
  if (palette > 0) at(x - 6, y - 58, lerp(.5, 1, palette), 0, () => alpha(clamp(palette * 2), () => {
    card(-94, -50, 100, 100);
    PALETTE.forEach((k, i) => { const a = -86 + (i % 3) * 30, b = -42 + Math.floor(i / 3) * 30; if (i === colorIdx) { rr(a - 2.5, b - 2.5, 29, 29, 7); c.fillStyle = BLUE; c.fill(); } rr(a, b, 24, 24, 6); c.fillStyle = 'rgba(0,0,0,.17)'; c.fill(); rr(a + 1, b + 1, 22, 22, 5); c.fillStyle = k; c.fill(); });
  }));
}

// ---- scenes -------------------------------------------------------------------
function sceneHook(t) { // 0 – 2
  c.fillStyle = PLUM; c.fillRect(0, 0, W, H);
  const o = { track: -5 }, S = 210, rows = [['See', 'something'], ['worth', 'sharing?']], beats = [[0, .5], [1, 1.5]], hits = [];
  rows.forEach((row, r) => {
    const gap = 58, ws = row.map(s => width(s, S, o)); let x = (W - ws[0] - ws[1] - gap) / 2;
    row.forEach((s, i) => {
      const b = beats[r][i], k = spring(t + .03 - b, 20, 11); hits.push([b, x + ws[i] / 2, 70]);
      if (t + .03 >= b) at(x + ws[i] / 2, 400 + r * 235, lerp(.72, 1, k), lerp(r + i === 1 ? .1 : -.1, 0, k), () => alpha(seg(t + .03, b, b + .06), () => text(s, 0, 0, S, s === 'sharing?' ? AMBER : CREAM, { ...o, align: 'center' })));
      x += ws[i] + gap;
    });
  });
  string(t, 800, hits, AMBER, 7);
}
function sceneTitle(t) { // 2 – 4.15: the word gets plucked, just like the icon
  const open = outX(seg(t, 1.93, 2.18));
  c.save(); c.beginPath(); c.rect(0, 800 - 800 * open, W, 800 * open + 280 * open); c.clip(); sunny();
  const S = 350, o = { track: -12 }, wp = width('Pluck', S, o), T = 440, x0 = (W - wp - 40 - T) / 2, tx = x0 + wp + 40 + T / 2, ty = 540;
  const k = spring(t - 1.98, 18, 9); at(x0 + wp / 2, ty + 118, lerp(.8, 1, k), 0, () => text('Pluck', 0, 0, S, INK, { ...o, align: 'center' }));
  const it = () => text('it.', -6, 118, S, INK, { ...o, align: 'center' });
  const lift = spring(t - 3, 13, 6), away = in3(seg(t, 3.6, 4.05));
  const drag = inOut(seg(t, 2.5, 2.9));
  if (t < 3) {
    const kk = spring(t - 2.23, 20, 10); if (t > 2.23) at(tx, ty, lerp(.7, 1, kk), 0, it);
    if (drag > 0) { const x = tx - T / 2, y = ty - T / 2; selection(x, y, T * drag, T * drag, false, 3.4); if (t > 2.9) handles(x, y, T, T, 2.6); arrowCursor(x + T * drag, y + T * drag, 3.6); }
  } else {
    const z = inOut(seg(t, 3.5, 4.1)), hx = lerp(tx - T / 2, -60, z), hy = lerp(ty - T / 2, -60, z), hw = lerp(T, W + 120, z), hh = lerp(T, H + 120, z);
    hole(hx, hy, hw, hh, lerp(98, 60, z));
    if (z > 0) { c.save(); squircle(hx, hy, hw, hh, lerp(98, 60, z)); c.clip(); alpha(seg(z, .02, .5), () => camera(t, () => desktop(barGrow(t)))); c.restore(); }
    at(tx + 110 * lift + 700 * away, ty - 125 * lift - 1100 * away, 1 + .05 * lift, .244 * lift + .8 * away, () => { creamTile(T, 98, clamp(lift, .05, 1.2)); it(); });
    if (t < 3.45) arrowCursor(tx + T / 2 + 110 * lift, ty + T / 2 - 125 * lift, 3.6);
  }
  c.restore();
}
const barGrow = t => spring(t - 3.75, 9, 6);

// camera keyframes: time, centre x, centre y, zoom
const CAM = [[3.5, 640, 340, 1.72], [4.3, 640, 360, 1.5], [5.6, 640, 360, 1.5], [7.8, 622, 346, 2.16], [10.6, 624, 344, 2.2], [11.1, 630, 332, 2.28], [12.35, 632, 332, 2.31], [12.75, 626, 338, 2.22], [14.3, 626, 338, 2.22], [15.4, 672, 350, 1.62], [20, 672, 350, 1.62]];
function camAt(t) { let i = 0; while (i < CAM.length - 2 && t > CAM[i + 1][0]) i++; const a = CAM[i], b = CAM[i + 1], k = inOut(seg(t, a[0], b[0])); return [1, 2, 3].map(j => lerp(a[j], b[j], k)); }
function camera(t, fn) {
  const [x, y, z] = camAt(t), bump = [5, 7.5, 14].reduce((s, h) => s + (t > h ? .02 * Math.exp(-(t - h) * 9) : 0), 0), Z = z * (1 + bump);
  c.save(); c.translate(W / 2, H / 2); c.scale(Z, Z); c.translate(-x, -y); fn(); c.restore();
}
// cursor path in window space: time, x, y
const CUR = [[4, 700, 480], [5.1, 640, 450], [5.95, 256, 94], [6.05, 256, 94], [7.4, 736, 440], [7.6, 740, 444], [8.0, ...HL[0]], [8.08, ...HL[0]], [8.55, ...HL[1]], [9.0, 582, 186], [9.05, 582, 186], [9.5, 634, 426], [10, ...ARR[0]], [10.05, ...ARR[0]], [10.4, ...ARR[1]], [10.95, 356, 210], [12.1, 356, 210], [12.5, 768, 384], [12.56, 768, 384], [12.8, 648, 384], [12.86, 648, 384], [13.03, ...CHECK[0]]];
function cursorAt(t) {
  const [a, b] = DRAW.chk; if (t >= a) { const p = checkAt(inOut(seg(t, a, b))); return t > b ? mix(p, [560, 150], inOut(seg(t, b, b + .5))) : p; }
  if (t > DRAW.arr[0] && t < DRAW.arr[1]) return mix(ARR[0], ARR[1], out3(seg(t, ...DRAW.arr)));
  let i = 0; while (i < CUR.length - 2 && t > CUR[i + 1][0]) i++; const p = CUR[i], q = CUR[i + 1], k = inOut(seg(t, p[0], q[0])); return [lerp(p[1], q[1], k), lerp(p[2], q[2], k)];
}
const STEPS = [[8, 'H', 'Highlight'], [9, 'R', 'Box it'], [10, 'A', 'Point at it'], [11, 'T', 'Say it'], [13, 'P', 'Sign it off']];
function sceneApp(t) { // 4 – 16
  const dimK = seg(t, 5, 5.1) * (1 - seg(t, 14, 14.12)), lifting = t >= 14.5;
  camera(t, () => {
    desktop(barGrow(t));
    c.save(); c.translate(OX, OY);
    const g = inOut(seg(t, 6.05, 7.4)), w = SEL.w * g, h = SEL.h * g;
    if (t >= 8 && !lifting) { c.save(); c.beginPath(); c.rect(SEL.x, SEL.y, SEL.w, SEL.h); c.clip(); annotations(t); c.restore(); }
    if (dimK > 0) { c.beginPath(); c.rect(-OX - 400, -OY - 400, DW + 800, DH + 800); c.rect(SEL.x, SEL.y, w, h); c.fillStyle = `rgba(0,0,0,${.47 * dimK})`; c.fill('evenodd'); }
    if (dimK > 0) alpha(dimK, () => {
      if (g <= 0) alpha(seg(t, 5.05, 5.2), () => pill('Select area', DW / 2 - OX, 54 - OY, 13, 10, true));
      else { selection(SEL.x, SEL.y, w, h); if (t > 7.4) handles(SEL.x, SEL.y, SEL.w, SEL.h, clamp(spring(t - 7.4, 25, 12), 0, 1.3)); }
      if (t > 7.5) toolbars(736, 440, t < 8 ? '' : t < 9 ? 'hl' : t < 10 ? 'rect' : t < 11 ? 'arrow' : t < 13 ? 'text' : 'pen', t > 12.5 && t < 12.95 ? spring(t - 12.5, 24, 12) : 0, t < 12.86 ? 0 : 3, spring(t - 7.5, 20, 10), t > 13.8);
    });
    if (lifting) hole(SEL.x, SEL.y, SEL.w, SEL.h, 16);
    const p = cursorAt(t);
    if (t > 11.05 && t < 12.1) ; else if (t < 5 || t > 14.05) { if (t < 14.4) arrowCursor(...p, 1); } else if ((t > 12.35 && t < 12.95) || (t > 7.5 && t < 7.7)) arrowCursor(...p, 1); else crossCursor(...p, .9);
    c.restore();
  });
  // white blink as the screen freezes
  alpha(.55 * (t >= 5 ? Math.exp(-(t - 5) * 16) : 0), () => { c.fillStyle = '#fff'; c.fillRect(0, 0, W, H); });
  // shortcut to start
  if (t > 4.35 && t < 5.6) { const k = spring(t - 4.4, 17, 9), o = out3(seg(t, 5.25, 5.55)); at(960, 905 + 260 * (1 - k) + 300 * o, 1, 0, () => { keycap('⇧', -105, 0, 180, tap(t, 5)); keycap('F1', 105, 0, 180, tap(t, 5)); }); }
  // tool shortcuts
  const veil = seg(t, 7.7, 8) * (1 - seg(t, 13.95, 14.4));
  if (veil > 0) { const g = c.createLinearGradient(0, 0, 560, 0); g.addColorStop(0, 'rgba(43,13,38,.94)'); g.addColorStop(.6, 'rgba(43,13,38,.8)'); g.addColorStop(1, 'rgba(43,13,38,0)'); alpha(veil, () => { c.fillStyle = g; c.fillRect(0, 0, 640, H); }); }
  STEPS.forEach(([b, key, label], i) => {
    const end = i < 4 ? (i === 3 ? 12.45 : STEPS[i + 1][0]) : 14; if (t < b - .1 || t > end + .02) return;
    const k = spring(t - b + .1, 18, 10), o = in3(seg(t, end - .12, end));
    alpha(1 - o, () => { at(215, 490 + 120 * (1 - k) - 90 * o, 1, 0, () => { keycap(key, 0, 0, 190, tap(t, b)); text(label, 0, 178, 54, CREAM, { align: 'center', weight: 700, track: -1 }); }); });
  });
  if (t > 12.4 && t < 12.98) { const k = spring(t - 12.42, 18, 10); at(215, 490 + 120 * (1 - k), 1, 0, () => { c.save(); shadow('rgba(20,0,15,.45)', 50, 20); squircle(-85, -85, 170, 170, 42); c.fillStyle = t < 12.86 ? RED : GREEN; c.fill(); c.restore(); text('Recolor', 0, 178, 54, CREAM, { align: 'center', weight: 700, track: -1 }); }); }
}
const CHAT = { x: 970, y: 84, w: 820, h: 912 }, SLOT = [1529, 516, .92];
function bubble(s, x, y, mine, k) { // y = top
  const o = { face: 'UI', weight: 500 }, w = width(s, 34, o) + 64; if (k <= 0) return;
  at(mine ? x : x, y + 70, lerp(.4, 1, k), 0, () => alpha(clamp(k * 2), () => { rr(mine ? -w : 0, -70, w, 70, 35); c.fillStyle = mine ? '#FF8A2E' : '#ECE6EA'; c.fill(); text(s, mine ? -w / 2 : w / 2, -34, 34, mine ? '#fff' : '#2A1525', { ...o, align: 'center', base: 'middle' }); }));
}
function sceneChat(t) { // slides over from 15.5; the shot lands at 16
  const up = out3(seg(t, 15.42, 15.82)), done = t >= 15.82;
  c.save(); c.translate(0, H * (1 - up)); c.fillStyle = CREAM; c.fillRect(0, 0, W, H);
  const hop = t > 16 ? Math.exp(-(t - 16) * 8) * Math.sin((t - 16) * 26) * 9 : 0;
  c.save(); c.translate(0, hop);
  const { x, y, w, h } = CHAT; c.save(); shadow('rgba(58,18,48,.22)', 70, 26); rr(x, y, w, h, 44); c.fillStyle = '#fff'; c.fill(); c.restore();
  c.beginPath(); c.arc(x + 76, y + 70, 32, 0, 7); c.fillStyle = vgrad(y + 38, y + 102, '#FFD84A', '#FF7A2F'); c.fill(); text('M', x + 76, y + 72, 32, '#fff', { align: 'center', base: 'middle', weight: 700 });
  text('Mira', x + 126, y + 82, 36, INK, { face: 'UI', weight: 700 }); c.fillStyle = '#F1E9EE'; c.fillRect(x, y + 132, w, 2);
  bubble('How are signups looking?', x + 40, y + 160, false, 1);
  if (t > 16) at(SLOT[0], SLOT[1], SLOT[2], 0, () => framed(t));
  c.save(); if (t > 16) { const k = spring(t - 16.5, 20, 9); if (k > 0) at(1312, 668, k, -.1 * k, () => { c.save(); shadow('rgba(58,18,48,.3)', 20, 6); c.beginPath(); c.arc(0, 0, 42, 0, 7); c.fillStyle = '#fff'; c.fill(); c.restore(); text('🎉', 0, 4, 46, '#000', { align: 'center', base: 'middle', face: 'UI' }); }); } c.restore();
  bubble('Best week yet', x + w - 40, y + 640, true, spring(t - 16.75, 20, 10)); bubble('Wow, ship it!', x + 40, y + 740, false, spring(t - 17.25, 20, 10));
  c.restore();
  [['Paste it', 15.75], ['anywhere.', 16]].forEach(([s, b], i) => { const k = spring(t - b, 18, 10); if (k > 0) at(130, 440 + i * 152 + 90 * (1 - k), 1, 0, () => alpha(clamp(k * 2), () => text(s, 0, 0, 156, i ? '#F0641E' : INK, { track: -5 }))); });
  const k = spring(t - 15.7, 17, 9); if (k > 0) { keycap('⌘', 205, 800 + 200 * (1 - k), 150, tap(t, 16)); keycap('V', 375, 800 + 200 * (1 - k), 150, tap(t, 16)); }
  c.restore(); return done;
}
function framed(t, lift = 0) { // the plucked shot with rounded corners
  c.save(); shadow(`rgba(43,13,38,${.25 + .3 * lift})`, 16 + 50 * lift, 5 + 26 * lift); squircle(-240, -173, 480, 346, 16); c.fillStyle = '#fff'; c.fill(); c.restore();
  c.save(); squircle(-240, -173, 480, 346, 16); c.clip(); shot(t); c.restore();
  squircle(-240, -173, 480, 346, 16); c.lineWidth = 1.5; c.strokeStyle = 'rgba(58,18,48,.12)'; c.stroke();
}
function flyingShot(t) { // 14.5 – 16, in screen space
  const [cx, cy, z] = camAt(t), sx = W / 2 + (OX + SEL.x + 240 - cx) * z, sy = H / 2 + (OY + SEL.y + 173 - cy) * z;
  const l = spring(t - 14.5, 12, 6), f = inOut(seg(t, 15.45, 16)), arc = Math.sin(Math.PI * f) * -90;
  at(lerp(sx + 90 * l, SLOT[0], f), lerp(sy - 70 * l, SLOT[1], f) + arc, lerp(z * (1 + .05 * l), SLOT[2], f), lerp(.105 * l, 0, f), () => framed(14.3, clamp(l) * (1 - f)));
}
function copyKeys(t) { if (t < 13.7 || t > 15.5) return; const k = spring(t - 13.72, 17, 9), o = in3(seg(t, 15.1, 15.4)); at(230, 890 + 340 * (1 - k) + 340 * o, 1, 0, () => { keycap('⌘', -85, 0, 150, tap(t, 14)); keycap('C', 85, 0, 150, tap(t, 14)); }); }

const headline = (lines, x, y, t, size, col, col2 = col) => lines.forEach((s, i) => { const k = spring(t - i * .12, 18, 11); if (k > 0) at(x, y + i * size * .98 + 80 * (1 - k), 1, 0, () => alpha(clamp(k * 2), () => text(s, 0, 0, size, i ? col2 : col, { track: -size * .028 }))); });
function sceneFull(t) { // 18
  c.save(); c.scale(1.5, 1.5); wallpaper(); menubar(); c.restore();
  const g = outX(seg(t, 0, .42)), x = lerp(660, 0, g), y = lerp(380, 0, g), w = W - 2 * x, h = H - 2 * y;
  c.beginPath(); c.rect(0, 0, W, H); c.rect(x, y, w, h); c.fillStyle = 'rgba(20,0,15,.5)'; c.fill('evenodd');
  headline(['Or grab', 'everything.'], 150, 500, t + .03, 210, '#fff');
  const k = spring(t - .1, 17, 9); if (k > 0) { keycap('⇧', 1390, 800 + 300 * (1 - k), 160, tap(t, .5)); keycap('F2', 1575, 800 + 300 * (1 - k), 160, tap(t, .5)); }
  c.save(); c.scale(1.7, 1.7); if (g < .98) selection(x / 1.7, y / 1.7, w / 1.7, h / 1.7, false); c.restore(); handles(x + 16, y + 16, w - 32, h - 32, 3);
}
function sceneColors(t) { // 19
  c.fillStyle = CREAM; c.fillRect(0, 0, W, H); headline(['Nine', 'colors.'], 150, 520, t + .03, 250, INK);
  PALETTE.forEach((k, i) => { const s = spring(t + .02 - i * .0625, 19, 9); if (s > 0) at(1180 + (i % 3) * 250, 290 + Math.floor(i / 3) * 250, s, .5 * (1 - s), () => { c.save(); shadow('rgba(58,18,48,.25)', 34, 14); squircle(-105, -105, 210, 210, 54); c.fillStyle = k; c.fill(); c.restore(); }); });
}
function sceneKeys(t) { // 20
  sunny(); headline(['Your', 'shortcuts.'], 150, 500, t + .03, 210, INK);
  const sets = [['⇧', 'F1'], ['⌥', 'S'], ['⌃', 'P'], ['⌘', '5']], i = clamp(Math.floor(t / .25), 0, 3), u = t - i * .25, k = i ? spring(u + .02, 26, 13) : spring(t + .03, 17, 9);
  sets[i].forEach((s, j) => keycap(s, 1370 + j * 260, 470 + 90 * (1 - k), 230, u < .16 && i ? 1 - u / .16 : 0));
}
function sceneMenu(t) { // 21
  c.save(); c.scale(5.6, 5.6); c.translate(-DW + W / 5.6, 0); wallpaper(); menubarBig(t); c.restore();
  headline(['Always in your', 'menu bar.'], 150, 620, t + .03, 190, '#fff');
  const k = inOut(seg(t, 0, .45)); arrowCursor(lerp(1500, 1092, k), lerp(760, 92, k), 4.6);
}
function menubarBig(t) { c.fillStyle = 'rgba(58,18,48,.42)'; c.fillRect(0, 0, DW, 26); if (t > .5) { rr(1116, 2.5, 28, 21, 5); c.fillStyle = `rgba(255,255,255,${.3})`; c.fill(); } viewfinder(1130, 13, .82 * (1 + .12 * (t > .5 ? Math.exp(-(t - .5) * 9) : 0)), '#fff'); text('Tue 9:41', 1264, 17.5, 13, '#fff', { face: 'UI', weight: 500, align: 'right' }); }

function sceneEnd(t) { // 22 – 27, t local
  c.fillStyle = PLUM; c.fillRect(0, 0, W, H);
  const slide = inOut(seg(t, .85, 1.35)), S = lerp(560, 430, slide), ix = lerp(960, 500, slide), iy = 520;
  const g = c.createRadialGradient(ix, iy, 0, ix, iy, 900); g.addColorStop(0, 'rgba(255,122,47,.34)'); g.addColorStop(1, 'rgba(255,122,47,0)'); c.fillStyle = g; c.fillRect(0, 0, W, H);
  alpha(seg(t, .3, .5) * (1 - seg(t, .9, 1.3)), () => string(t, iy, [[.5, 960, 120]], AMBER, 7));
  const k = spring(t + .03, 16, 9), jolt = t > .5 ? Math.exp(-(t - .5) * 9) * Math.sin((t - .5) * 34) * .05 : 0;
  at(ix, iy, S / 824 * k * (1 + jolt), 0, () => {
    c.translate(-512, -512);
    c.save(); shadow('rgba(0,0,0,.4)', 60, 26); squircle(100, 100, 824, 824, 186); c.fillStyle = vgrad(100, 924, '#FFD84A', '#FFB020', '#FF7A2F'); c.fill(); c.restore();
    const q = spring(t - .22, 20, 10); if (q > 0) at(425, 599, q, 0, () => hole(-189, -189, 378, 378, 84));
    const f = seg(t, .22, .5), land = spring(t - .5, 15, 7); if (f > 0) { const e = in3(f); at(lerp(1500, 585, e) , lerp(-900, 427, e) - 26 * (t > .5 ? Math.sin((t - .5) * 15) * Math.exp(-(t - .5) * 7) : 0), lerp(1.7, 1, e), lerp(1.7, .2443, e) + (t > .5 ? .12 * Math.exp(-(t - .5) * 7) * Math.sin((t - .5) * 15) : 0), () => creamTile(378, 84, 1)); }
  });
  const a = outX(seg(t, 1.0, 1.6)); if (a > 0) { c.save(); c.beginPath(); c.rect(760, 0, W, H); c.clip(); alpha(a, () => text('Pluck', 790 - 200 * (1 - a), 545, 300, CREAM, { track: -10 })); c.restore(); }
  ['Capture.', 'Annotate.', 'Copy.'].reduce((x, s, i) => { const q = spring(t - 1.5 - i * .25, 18, 10), w = width(s, 66, { weight: 700, track: -1 }); if (q > 0) at(x, 660 + 50 * (1 - q), 1, 0, () => alpha(clamp(q * 2), () => text(s, 0, 0, 66, AMBER, { weight: 700, track: -1 }))); return x + w + 22; }, 806);
  const u = out3(seg(t, 2.5, 3)); alpha(u, () => { text('github.com/hamitaksln/pluck', W / 2, 915 + 30 * (1 - u), 46, CREAM, { align: 'center', weight: 600 }); text('macOS 15+  ·  Apple Silicon', W / 2, 972 + 30 * (1 - u), 32, 'rgba(255,243,220,.62)', { align: 'center', weight: 500 }); });
}

function draw(ctx, t) {
  c = ctx; c.setTransform(1, 0, 0, 1, 0, 0); c.globalAlpha = 1; noShadow();
  if (t < 2.2) sceneHook(t);
  if (t >= 1.93 && t < 4.1) sceneTitle(t);
  if (t >= 4.1 && t < 15.85) sceneApp(t);
  if (t >= 13.7 && t < 15.5) copyKeys(t);
  if (t >= 15.42 && t < 18) sceneChat(t);
  if (t >= 14.5 && t < 16) flyingShot(t);
  if (t >= 18 && t < 19) sceneFull(t - 18);
  if (t >= 19 && t < 20) sceneColors(t - 19);
  if (t >= 20 && t < 21) sceneKeys(t - 20);
  if (t >= 21 && t < 22) sceneMenu(t - 21);
  if (t >= 22) sceneEnd(t - 22);
}

// ---- frame export: averages sub-frames over a half-open shutter, then dithers -----
const canvas = document.getElementById('c'), g2 = canvas.getContext('2d', { willReadFrequently: true });
const acc = new Float32Array(W * H * 4), noise = Float32Array.from({ length: 65537 }, () => Math.random());
async function frame(n, fps = 60, subs = 8) {
  acc.fill(0);
  for (let s = 0; s < subs; s++) { draw(g2, (n + s / subs * .5) / fps); const d = g2.getImageData(0, 0, W, H).data; for (let i = 0; i < d.length; i++) acc[i] += d[i]; }
  const o = new Uint8ClampedArray(acc.length), off = (n * 7919) % 65537; for (let i = 0; i < o.length; i++) o[i] = Math.floor(acc[i] / subs + noise[(i + off) % 65537]);
  return o;
}
window.exportFrame = async (n, fps, subs, url) => { await fetch(url, { method: 'POST', body: await frame(n, fps, subs) }); };
window.ready = Promise.all(['800 40px Display', '500 40px UI'].map(f => document.fonts.load(f)));
