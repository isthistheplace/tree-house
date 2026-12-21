// Color math done once per change, on the CPU. Matrices are row-major arrays of 9.

export const mul = (a, b) => a.map((_, i) => {
  const r = (i / 3 | 0) * 3, c = i % 3;
  return a[r] * b[c] + a[r + 1] * b[c + 3] + a[r + 2] * b[c + 6];
});
export const apply = (m, v) => [0, 3, 6].map(i => m[i] * v[0] + m[i + 1] * v[1] + m[i + 2] * v[2]);
export function invert(m) {
  const [a, b, c, d, e, f, g, h, i] = m;
  const A = e * i - f * h, B = f * g - d * i, C = d * h - e * g, det = a * A + b * B + c * C;
  return [A, c * h - b * i, b * f - c * e, B, a * i - c * g, c * d - a * f, C, b * g - a * h, a * e - b * d].map(v => v / det);
}
const xyz = (x, y) => [x / y, 1, (1 - x - y) / y];
const D65 = xyz(0.3127, 0.3290);
/** RGB to XYZ from the corners of a color space, white at D65. */
function toXYZ(r, g, b) {
  const p = [r, g, b].map(c => xyz(...c));
  const m = [p[0][0], p[1][0], p[2][0], p[0][1], p[1][1], p[2][1], p[0][2], p[1][2], p[2][2]];
  const s = apply(invert(m), D65);
  return m.map((v, i) => v * s[i % 3]);
}
const P3 = toXYZ([0.680, 0.320], [0.265, 0.690], [0.150, 0.060]);
const SRGB = toXYZ([0.640, 0.330], [0.300, 0.600], [0.150, 0.060]);
const VGAMUT = toXYZ([0.730, 0.280], [0.165, 0.840], [0.100, -0.030]);
export const IDENTITY = [1, 0, 0, 0, 1, 0, 0, 0, 1];
export const SRGB_TO_P3 = mul(invert(P3), SRGB);
export const P3_TO_SRGB = invert(SRGB_TO_P3);
export const VGAMUT_TO_P3 = mul(invert(P3), VGAMUT);

/** The color of light at a temperature. A positive tint means greener light, so correcting it adds magenta. */
function light(t, tint) {
  const u = (0.860117757 + 1.54118254e-4 * t + 1.28641212e-7 * t * t) / (1 + 8.42420235e-4 * t + 7.08145163e-7 * t * t);
  const v = (0.317398726 + 4.22806245e-5 * t + 4.20481691e-8 * t * t) / (1 - 2.89741816e-5 * t + 1.61456053e-7 * t * t);
  const w = v + tint / 3000, k = 2 * u - 8 * w + 4;
  return xyz(3 * u / k, 2 * w / k);
}
const BRADFORD = [0.8951, 0.2664, -0.1614, -0.7502, 1.7135, 0.0367, 0.0389, -0.0685, 1.0296];
/** Works on linear P3. 6500 K and tint 0 leave the photo as it is. */
export function balanceMatrix({ temperature, tint }) {
  if (temperature === 6500 && tint === 0) return IDENTITY;
  const from = apply(BRADFORD, light(temperature, tint)), to = apply(BRADFORD, light(6500, 0));
  const s = to.map((v, i) => v / from[i]);
  const adapt = mul(invert(BRADFORD), mul([s[0], 0, 0, 0, s[1], 0, 0, 0, s[2]], BRADFORD));
  return mul(invert(P3), mul(adapt, P3));
}

/** The white balance that turns this linear P3 color grey, or null for black. */
export function neutralize(rgb) {
  if (Math.min(...rgb) < 1e-4) return null;
  const off = (m, t) => {
    const [r, g, b] = apply(balanceMatrix({ temperature: 1e6 / m, tint: t }), rgb).map(v => Math.max(v, 1e-6));
    return [Math.log(r / b), Math.log(g * g / (r * b))];
  };
  const lo = 1e6 / 12000, hi = 500;
  let m = 1e6 / 6500, t = 0, e = off(m, t);
  for (let i = 0; i < 12 && Math.abs(e[0]) + Math.abs(e[1]) > 0.002; i++) {
    const a = off(m + 4, t), b = off(m, t + 3);
    const p = (a[0] - e[0]) / 4, q = (a[1] - e[1]) / 4, r = (b[0] - e[0]) / 3, s = (b[1] - e[1]) / 3, det = p * s - q * r;
    if (Math.abs(det) < 1e-12) break;
    m = Math.min(Math.max(m - (e[0] * s - e[1] * r) / det, lo), hi);
    t = Math.min(Math.max(t - (e[1] * p - e[0] * q) / det, -150), 150);
    e = off(m, t);
  }
  return { temperature: Math.round(1e6 / m / 10) * 10, tint: Math.round(t) };
}

/** A color with no brightness of its own, to tint shadows, midtones or highlights with. */
export function wheelTint(hue) {
  const h = ((hue % 360) + 360) % 360 / 60;
  const c = [0, 4, 2].map(o => Math.min(Math.max(Math.abs((h + o) % 6 - 3) - 1, 0), 1));
  const y = c[0] * 0.2290 + c[1] * 0.6917 + c[2] * 0.0793;
  return c.map(v => v - y);
}
