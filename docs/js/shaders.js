// GPU code. The tone, color, grading, grain and dither steps are ports of Kernels.swift in the Mac app.
// Colors are linear Display P3; tonal work happens in gamma space. Row 0 is the top of the photo.

const COMMON = `#version 300 es
precision highp float; precision highp int; precision highp sampler2D;
in vec2 at; out vec4 result;
vec3 enc(vec3 c) { return sign(c) * pow(abs(c), vec3(1.0 / 2.2)); }
vec3 dec(vec3 c) { return sign(c) * pow(abs(c), vec3(2.2)); }
vec3 srgbEnc(vec3 c) { vec3 a = abs(c); return sign(c) * mix(1.055 * pow(a, vec3(1.0 / 2.4)) - 0.055, a * 12.92, vec3(lessThanEqual(a, vec3(0.0031308)))); }
vec3 srgbDec(vec3 c) { vec3 a = abs(c); return sign(c) * mix(pow((a + 0.055) / 1.055, vec3(2.4)), a / 12.92, vec3(lessThanEqual(a, vec3(0.04045)))); }
float luma(vec3 c) { return dot(c, vec3(0.2290, 0.6917, 0.0793)); }
`;

export const VERTEX = `#version 300 es
out vec2 at;
uniform float flipY;
void main() {
  vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
  at = p; vec2 c = p * 2.0 - 1.0;
  gl_Position = vec4(c.x, flipY > 0.5 ? -c.y : c.y, 0.0, 1.0);
}`;

/** File pixels to linear P3. mode: 0 P3-encoded, 1 sRGB-encoded, 2 already linear P3 (RAW). */
const READ = `
uniform sampler2D photo; uniform int mode; uniform mat3 fromSRGB;
vec3 readPhoto(vec2 p) {
  vec3 c = texture(photo, p).rgb;
  if (mode == 2) return c;
  c = srgbDec(c);
  return mode == 1 ? fromSRGB * c : c;
}`;

export const SHADERS = {
  read: COMMON + READ + `
void main() { result = vec4(readPhoto(at), 1.0); }`,

  blur: COMMON + `
uniform sampler2D image; uniform vec2 dir; uniform float sigma;
void main() {
  vec4 sum = vec4(0.0); float total = 0.0;
  int n = int(ceil(sigma * 3.0));
  for (int i = -n; i <= n; i++) {
    float w = exp(-0.5 * float(i * i) / (sigma * sigma));
    sum += texture(image, at + dir * float(i)) * w; total += w;
  }
  result = sum / total;
}`,

  // V-Log, white balance, exposure and the starting tone of RAW files.
  balance: COMMON + READ + `
uniform sampler2D smoothed; uniform bool eightBit, vlog;
uniform vec4 region; uniform mat3 wb, toSRGB, fromVGamut;
uniform float gain, brightest, punch; uniform sampler2D base; uniform bool useBase;
void main() {
  vec2 p = region.xy + at * region.zw;
  vec3 c = readPhoto(p);
  if (eightBit) {
    // 8-bit photos store smooth gradients as visible steps. Where a pixel is within about
    // one step of its surroundings, use the smooth value; leave real detail alone.
    vec3 a = srgbEnc(c), b = srgbEnc(texture(smoothed, p).rgb), d = abs(a - b) * 255.0;
    float keep = smoothstep(0.75, 1.5, max(d.r, max(d.g, d.b)));
    c = srgbDec(mix(b, a, keep));
  }
  if (vlog) {
    vec3 v = srgbEnc(mode == 2 ? c : toSRGB * c);
    vec3 low = (v - 0.125) / 5.6, high = pow(vec3(10.0), (v - 0.598206) / 0.241514) - 0.00873;
    c = fromVGamut * mix(high, low, vec3(lessThan(v, vec3(0.181))));
  }
  c = wb * c * gain;
  // Ease bright areas towards white, keeping the ratio between channels, so they never turn flat.
  const float knee = 0.5;
  float top = max(c.r, max(c.g, c.b));
  if (top > knee && brightest > 1.0) {
    float t = (top - knee) / (1.0 - knee), m = (brightest - knee) / (1.0 - knee);
    c *= (knee + (1.0 - knee) * t * (1.0 + t / (m * m)) / (1.0 + t)) / top;
  }
  if (useBase) {
    vec3 g = clamp(enc(c), 0.0, 1.0) * (1023.0 / 1024.0) + 0.5 / 1024.0;
    c = dec(vec3(texture(base, vec2(g.r, 0.5)).r, texture(base, vec2(g.g, 0.5)).r, texture(base, vec2(g.b, 0.5)).r));
  }
  if (punch > 0.0) {
    vec3 g = enc(c), x = clamp(g, 0.0, 1.0);
    c = dec(g + punch * 0.9 * x * (1.0 - x) * (2.0 * x - 1.0));
  }
  result = vec4(c, 1.0);
}`,

  // Averages nearby pixels that look alike, more freely for color than for brightness.
  denoise: COMMON + `
uniform sampler2D image; uniform vec2 px; uniform float amount;
void main() {
  vec3 m = enc(texture(image, at).rgb); float my = luma(m); vec3 mc = m - my;
  float sy = 0.004 + amount * 0.05, sc = 0.02 + amount * 0.14;
  float y = 0.0, wy = 0.0; vec3 c = vec3(0.0); float wc = 0.0;
  for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
    vec3 s = enc(texture(image, at + vec2(i, j) * px).rgb); float v = luma(s); vec3 k = s - v;
    float near = exp(-float(i * i + j * j) / 4.5), dy = (v - my) / sy, dv = (v - my) / (sy * 3.0);
    vec3 dc = (k - mc) / sc;
    float a = near * exp(-0.5 * dy * dy), b = near * exp(-0.5 * (dot(dc, dc) + dv * dv));
    y += v * a; wy += a; c += k * b; wc += b;
  }
  result = vec4(dec(mix(m, y / wy + c / wc, min(amount * 2.0, 1.0))), 1.0);
}`,

  mask: COMMON + `
uniform sampler2D image;
void main() { float v = pow(clamp(luma(texture(image, at).rgb), 0.0, 1.0), 1.0 / 2.2); result = vec4(v, v * v, 0.0, 1.0); }`,

  // Guided filter: fit "a * v + b" for each neighbourhood, so brightening shadows leaves no halos.
  fit: COMMON + `
uniform sampler2D image;
void main() {
  vec2 s = texture(image, at).rg; float a = max(s.g - s.r * s.r, 0.0); a = a / (a + 0.01);
  result = vec4(a, s.r * (1.0 - a), 0.0, 1.0);
}`,

  look: COMMON + `
uniform sampler2D image, fitted, curves;
uniform vec4 region, light, wheelS, wheelM, wheelH; uniform vec2 ends, reach;
uniform vec3 bands[8]; uniform float vibrance, saturation;
uniform bool useTone, useCurves, useColor, useGrade;

vec3 toHSV(vec3 c) {
  float mx = max(c.r, max(c.g, c.b)), mn = min(c.r, min(c.g, c.b)), d = mx - mn, h = 0.0;
  if (d > 1e-5) {
    if (mx == c.r) h = mod((c.g - c.b) / d + 6.0, 6.0);
    else if (mx == c.g) h = (c.b - c.r) / d + 2.0;
    else h = (c.r - c.g) / d + 4.0;
  }
  return vec3(h * 60.0, mx > 1e-5 ? d / mx : 0.0, mx);
}
vec3 fromHSV(vec3 c) {
  vec3 p = abs(fract(vec3(c.x / 360.0) + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
  return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}
// Approaches "most" gradually instead of stopping dead, so strong colors keep their shading.
float limited(float amount, float most) {
  if (amount <= 1.0) return amount;
  float room = max(most - 1.0, 1e-4);
  return 1.0 + room * (1.0 - exp(-(amount - 1.0) / room));
}
vec3 tone(vec3 s) {
  float v = pow(clamp(luma(s), 0.0, 1.0), 1.0 / 2.2);
  vec2 f = texture(fitted, region.xy + at * region.zw).rg;
  float m = clamp(f.r * v + f.g, 0.0, 1.0);
  float wh = smoothstep(0.35, 1.0, m), ws = 1.0 - smoothstep(0.0, 0.55, m);
  vec3 c = s * exp2(light.y * wh + light.z * 2.0 * ws);
  float detail = clamp((v + 0.05) / (m + 0.05), 0.5, 2.0);
  c *= pow(detail, light.w * 1.6);
  vec3 g = enc(c), x = clamp(g, 0.0, 1.0), k = 1.0 - x;
  g += light.x * 0.9 * x * k * (2.0 * x - 1.0) + ends.x * 0.2 * x * x * x + ends.y * 0.15 * k * k * k * k;
  return dec(g);
}
vec3 curved(vec3 s) {
  vec3 g = clamp(srgbEnc(s), 0.0, 1.0) * (1023.0 / 1024.0) + 0.5 / 1024.0;
  return srgbDec(vec3(texture(curves, vec2(g.r, 0.5)).r, texture(curves, vec2(g.g, 0.5)).g, texture(curves, vec2(g.b, 0.5)).b));
}
vec3 color(vec3 s) {
  vec3 g = clamp(enc(s), 0.0, 1.0), hsv = toHSV(g), d = vec3(0.0);
  float centers[9] = float[9](0.0, 30.0, 60.0, 120.0, 180.0, 240.0, 275.0, 315.0, 360.0);
  for (int i = 0; i < 8; i++) if (hsv.x >= centers[i] && hsv.x < centers[i + 1])
    d = mix(bands[i], bands[(i + 1) % 8], smoothstep(0.0, 1.0, (hsv.x - centers[i]) / (centers[i + 1] - centers[i])));
  // Greys and near-blacks have no reliable hue: boosting them only turns noise into color blotches.
  float chroma = smoothstep(0.02, 0.25, hsv.y) * smoothstep(0.01, 0.06, hsv.y * hsv.z);
  if (d.x != 0.0) {
    vec3 turned = fromHSV(vec3(mod(hsv.x + d.x * 30.0 * chroma + 360.0, 360.0), hsv.yz));
    float lt = luma(turned);
    g = lt > 1e-4 ? turned * (luma(g) / lt) : turned;
  }
  if (d.z != 0.0) g *= limited(exp2(d.z * 0.6 * chroma), 1.0 / max(max(g.r, max(g.g, g.b)), 1e-4));
  float y = luma(g);
  // Vibrance favours muted colors and goes easier on skin tones.
  float skin = 1.0 - 0.5 * smoothstep(0.0, 1.0, 1.0 - min(abs(hsv.x - 25.0), 25.0) / 25.0);
  float vib = vibrance >= 0.0 ? vibrance * pow(max(1.0 - hsv.y, 0.0), 1.5) * skin * smoothstep(0.0, 0.12, hsv.z) : vibrance * 0.8 * (1.0 - 0.5 * hsv.y);
  float amount = (1.0 + saturation) * (1.0 + vib) * max(1.0 + d.y * chroma, 0.0);
  float room = min((1.0 - y) / max(max(g.r, max(g.g, g.b)) - y, 1e-4), y / max(y - min(g.r, min(g.g, g.b)), 1e-4));
  return dec(clamp(y + (g - y) * limited(amount, room), 0.0, 1.0));
}
vec3 grade(vec3 s) {
  vec3 g = clamp(enc(s), 0.0, 1.0);
  float y = luma(g), v = pow(clamp(y, 0.0, 1.0), exp2(-reach.y)), r = 0.25 + 0.45 * reach.x;
  float ws = 1.0 - smoothstep(0.0, r + 0.1, v), wh = smoothstep(0.9 - r, 1.0, v), wm = (1.0 - ws) * (1.0 - wh);
  vec4 c = wheelS * ws + wheelM * wm + wheelH * wh;
  g += c.rgb * smoothstep(0.0, 0.1, y);
  float lift = c.w * 1.2 * y * (1.0 - y);
  g = lift < 0.0 ? g * (y + lift) / max(y, 1e-4) : g + lift;
  return dec(clamp(g, 0.0, 1.0));
}
void main() {
  vec3 c = texture(image, at).rgb;
  if (useTone) c = tone(c);
  if (useCurves) c = curved(c);
  if (useColor) c = color(c);
  if (useGrade) c = grade(c);
  result = vec4(c, 1.0);
}`,

  // Crop and rotation, sharpening, vignette, grain, and rounding to 8 bits with dither.
  finish: COMMON + `
uniform sampler2D image; uniform mat3 place, toSRGB; uniform vec4 region, view;
uniform vec2 size, offset, px; uniform float sharpen, vignette, scale; uniform vec3 grain; uniform bool wide;
float cell(ivec2 p, uint seed) {
  uint h = uint(p.x) * 374761393u + uint(p.y) * 668265263u + seed * 2246822519u;
  h = (h ^ (h >> 13)) * 1274126177u; h ^= h >> 16; h *= 2654435769u; h ^= h >> 15;
  return float(h & 0xffffffu) / 16777215.0 * 2.0 - 1.0;
}
float noise(vec2 p, uint seed) {
  vec2 f = fract(p); ivec2 i = ivec2(floor(p)); f = f * f * (3.0 - 2.0 * f);
  return mix(mix(cell(i, seed), cell(i + ivec2(1, 0), seed), f.x), mix(cell(i + ivec2(0, 1), seed), cell(i + ivec2(1, 1), seed), f.x), f.y);
}
void main() {
  vec2 o = view.xy + at * view.zw, pos = o * size;
  vec2 q = ((place * vec3(o, 1.0)).xy - region.xy) / region.zw;
  vec3 c = texture(image, q).rgb;
  if (sharpen > 0.0) {
    vec3 b = c * 0.25;
    b += (texture(image, q + vec2(px.x, 0)).rgb + texture(image, q - vec2(px.x, 0)).rgb + texture(image, q + vec2(0, px.y)).rgb + texture(image, q - vec2(0, px.y)).rgb) * 0.125;
    b += (texture(image, q + px).rgb + texture(image, q - px).rgb + texture(image, q + vec2(px.x, -px.y)).rgb + texture(image, q + vec2(-px.x, px.y)).rgb) * 0.0625;
    float a = luma(enc(max(c, 0.0))), d = clamp((a - luma(enc(max(b, 0.0)))) * sharpen * 2.5, -0.12, 0.12);
    c *= pow(max(a + d, 0.0) / max(a, 1e-3), 2.2);
  }
  float edge = smoothstep(0.3, 1.0, length((o - 0.5) * 2.0) / 1.41421356);
  vec3 g = enc(c * exp2(vignette * 2.5 * edge));
  if (grain.x > 0.0) {
    vec2 p = pos / scale / grain.y;
    float n = noise(p, 1u) + noise(p * 0.5 + 17.3, 2u) * 0.5;
    float fine = noise(p * 2.1 + 5.7, 3u) + noise(p * 0.27 + 3.1, 4u) * 0.7;
    n = mix(n, n * 0.6 + fine, grain.z);
    float v = clamp(luma(g), 0.0, 1.0);
    g += n * min(1.0, grain.y * scale) * grain.x * 0.16 * (0.25 + 3.0 * v * (1.0 - v));
  }
  c = dec(clamp(g, 0.0, 1.0));
  if (!wide) c = clamp(toSRGB * c, 0.0, 1.0);
  // Rounding to 8 bits turns soft gradients into bands. Less than one step of noise first
  // makes the rounding average out. Pure black and pure white stay pure.
  ivec2 i = ivec2(floor(gl_FragCoord.xy + offset));
  vec3 n = 0.5 * vec3(cell(i, 11u) + cell(i, 12u), cell(i, 13u) + cell(i, 14u), cell(i, 15u) + cell(i, 16u));
  g = clamp(srgbEnc(c), 0.0, 1.0);
  result = vec4(g + n * min(min(g, 1.0 - g) * 255.0, 1.0) / 255.0, 1.0);
}`,
};
