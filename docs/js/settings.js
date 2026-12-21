// Everything done to a photo. Names and ranges match EditSettings.swift in the Mac app,
// so edits and presets mean the same thing in both.

export const BANDS = [
  ['Red', 0], ['Orange', 30], ['Yellow', 60], ['Green', 120],
  ['Aqua', 180], ['Blue', 240], ['Purple', 275], ['Magenta', 315],
];
const line = () => [{ x: 0, y: 0 }, { x: 1, y: 1 }];
const wheel = () => ({ hue: 0, amount: 0, luminance: 0 });

export const defaults = () => ({
  exposure: 0, contrast: 0, highlights: 0, shadows: 0, whites: 0, blacks: 0,
  curves: { rgb: line(), red: line(), green: line(), blue: line() },
  whiteBalance: { temperature: 6500, tint: 0 },
  vibrance: 0, saturation: 0,
  bands: BANDS.map(() => ({ hue: 0, saturation: 0, luminance: 0 })),
  grade: { shadows: wheel(), midtones: wheel(), highlights: wheel(), blending: 50, balance: 0 },
  clarity: 0, vignette: 0, grainAmount: 0, grainSize: 25, grainRoughness: 50,
  sharpening: 0, noiseReduction: 0,
  quarterTurns: 0, flipped: false, straighten: 0,
  crop: { x: 0, y: 0, width: 1, height: 1 },
  vlog: false, // phone only: the photo was shot in V-Log
});

export const copy = v => JSON.parse(JSON.stringify(v));
export const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
/** Fills in anything an older save is missing. */
export const complete = s => ({ ...defaults(), ...copy(s || {}) });

/** What copy, paste and presets carry. Crop, rotation and V-Log belong to one photo. */
export const GROUPS = {
  light: ['exposure', 'contrast', 'highlights', 'shadows', 'whites', 'blacks'],
  curves: ['curves'], whiteBalance: ['whiteBalance'],
  color: ['vibrance', 'saturation', 'bands'], grading: ['grade'],
  effects: ['clarity', 'vignette', 'grainAmount', 'grainSize', 'grainRoughness'],
  detail: ['sharpening', 'noiseReduction'],
};
export const GEOMETRY = ['quarterTurns', 'flipped', 'straighten', 'crop'];
export function look(s) {
  const out = {};
  for (const k of Object.values(GROUPS).flat()) out[k] = copy(s[k]);
  return out;
}

export function rotate(s, clockwise) {
  // The turn is applied before the flip, so a flipped photo turns the other way.
  s.quarterTurns = (s.quarterTurns + (clockwise !== s.flipped ? 1 : 3)) % 4;
  const c = s.crop;
  s.crop = clockwise
    ? { x: 1 - c.y - c.height, y: c.x, width: c.height, height: c.width }
    : { x: c.y, y: 1 - c.x - c.width, width: c.height, height: c.width };
}
export function flip(s) {
  s.flipped = !s.flipped;
  s.straighten = -s.straighten;
  s.crop.x = 1 - s.crop.x - s.crop.width;
}

/** Smooth curve that never overshoots its points (monotone cubic, Fritsch-Carlson). */
export function curve(points) {
  const p = [...points].sort((a, b) => a.x - b.x), n = p.length;
  const d = [], m = new Array(n).fill(0);
  for (let i = 0; i < n - 1; i++) d[i] = (p[i + 1].y - p[i].y) / Math.max(p[i + 1].x - p[i].x, 1e-6);
  if (n > 1) {
    m[0] = d[0]; m[n - 1] = d[n - 2];
    for (let i = 1; i < n - 1; i++) m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
    for (let i = 0; i < n - 1; i++) {
      if (d[i] === 0) { m[i] = m[i + 1] = 0; continue; }
      const a = m[i] / d[i], b = m[i + 1] / d[i], h = a * a + b * b;
      if (h > 9) { const t = 3 / Math.sqrt(h); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i]; }
    }
  }
  return x => {
    if (x <= p[0].x) return p[0].y;
    if (x >= p[n - 1].x) return p[n - 1].y;
    let i = 0;
    while (p[i + 1].x <= x) i++;
    const h = Math.max(p[i + 1].x - p[i].x, 1e-6), t = (x - p[i].x) / h, t2 = t * t, t3 = t2 * t;
    const y = (2 * t3 - 3 * t2 + 1) * p[i].y + (t3 - 2 * t2 + t) * h * m[i]
      + (-2 * t3 + 3 * t2) * p[i + 1].y + (t3 - t2) * h * m[i + 1];
    return Math.min(Math.max(y, 0), 1);
  };
}

/** Crop dragging, the same rules as CropMath.swift. `ratio` is width / height in 0...1 units, or null. */
export function dragCrop(c, hx, hy, dx, dy, ratio) {
  const min = 0.05, clamp = (v, lo, hi) => Math.min(Math.max(v, lo), Math.max(lo, hi));
  if (!hx && !hy) return { ...c, x: clamp(c.x + dx, 0, 1 - c.width), y: clamp(c.y + dy, 0, 1 - c.height) };
  const right = c.x + c.width, bottom = c.y + c.height;
  const roomW = hx > 0 ? 1 - c.x : hx < 0 ? right : 2 * Math.min(c.x + c.width / 2, 1 - c.x - c.width / 2);
  const roomH = hy > 0 ? 1 - c.y : hy < 0 ? bottom : 2 * Math.min(c.y + c.height / 2, 1 - c.y - c.height / 2);
  let w = c.width + hx * dx, h = c.height + hy * dy;
  if (ratio) {
    if (!hx) w = h * ratio; else if (hy) w = Math.max(w, h * ratio);
    w = clamp(w, Math.max(min, min * ratio), Math.min(roomW, roomH * ratio));
    h = w / ratio;
  } else {
    w = hx ? clamp(w, min, roomW) : c.width;
    h = hy ? clamp(h, min, roomH) : c.height;
  }
  const x = hx > 0 ? c.x : hx < 0 ? right - w : c.x + (c.width - w) / 2;
  const y = hy > 0 ? c.y : hy < 0 ? bottom - h : c.y + (c.height - h) / 2;
  return { x: Math.max(x, 0), y: Math.max(y, 0), width: w, height: h };
}
export function fitCrop(c, r) {
  const w = Math.min(1, r), h = w / r;
  return {
    x: Math.min(Math.max(c.x + c.width / 2 - w / 2, 0), 1 - w),
    y: Math.min(Math.max(c.y + c.height / 2 - h / 2, 0), 1 - h), width: w, height: h,
  };
}
