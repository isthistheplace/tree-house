// Draws a photo with its edits. The same steps run for the screen and for export,
// on any part of the photo at any size, so what you see is what you save.
import { SHADERS, VERTEX } from './shaders.js';
import { IDENTITY, SRGB_TO_P3, P3_TO_SRGB, VGAMUT_TO_P3, apply, balanceMatrix, neutralize, wheelTint } from './color.js';
import { curve, defaults, same } from './settings.js';

const LOW = 1024; // long edge of the small copy used for wide blurs
const FULL = [0, 0, 1, 1];
const neutral = defaults();

export class Engine {
  constructor(canvas) {
    this.canvas = canvas;
    const gl = this.gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false, stencil: false, powerPreference: 'high-performance' });
    if (!gl) throw new Error('This browser has no WebGL 2, which Tree House needs. Updating the phone should fix it.');
    if (!gl.getExtension('EXT_color_buffer_float') && !gl.getExtension('EXT_color_buffer_half_float'))
      throw new Error('This phone can’t draw in high precision, which Tree House needs for smooth color.');
    this.wide = false;
    if ('drawingBufferColorSpace' in gl && matchMedia('(color-gamut: p3)').matches) {
      gl.drawingBufferColorSpace = 'display-p3';
      this.wide = gl.drawingBufferColorSpace === 'display-p3';
    }
    this.maxSize = gl.getParameter(gl.MAX_TEXTURE_SIZE);
    this.programs = {}; this.targets = {};
    for (const name in SHADERS) this.programs[name] = this.compile(name);
    gl.bindVertexArray(gl.createVertexArray());
    this.curveTex = gl.createTexture(); this.baseTex = gl.createTexture();
  }

  compile(name) {
    const gl = this.gl, program = gl.createProgram();
    for (const [type, text] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, SHADERS[name]]]) {
      const s = gl.createShader(type);
      gl.shaderSource(s, text); gl.compileShader(s); gl.attachShader(program, s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(`${name}: ${gl.getShaderInfoLog(s)}`);
    }
    gl.linkProgram(program);
    const at = {}, n = gl.getProgramParameter(program, gl.ACTIVE_UNIFORMS) || 0;
    for (let i = 0; i < n; i++) {
      const u = gl.getActiveUniform(program, i);
      at[u.name.replace('[0]', '')] = { loc: gl.getUniformLocation(program, u.name), type: u.type };
    }
    return { program, at };
  }

  target(name, w, h, bytes = false) {
    const gl = this.gl, old = this.targets[name];
    if (old && old.w === w && old.h === h) return old;
    if (old) { gl.deleteTexture(old.tex); gl.deleteFramebuffer(old.fb); }
    const tex = gl.createTexture(), fb = gl.createFramebuffer();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texStorage2D(gl.TEXTURE_2D, 1, bytes ? gl.RGBA8 : gl.RGBA16F, w, h);
    this.filter(gl.LINEAR);
    gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    return this.targets[name] = { tex, fb, w, h };
  }
  drop(...names) {
    for (const n of names) {
      const t = this.targets[n];
      if (t) { this.gl.deleteTexture(t.tex); this.gl.deleteFramebuffer(t.fb); delete this.targets[n]; }
    }
  }
  filter(min) {
    const gl = this.gl;
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, min);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  }

  /** Runs one step. `to` is a target, or null for the canvas. */
  run(name, to, values) {
    const gl = this.gl, { program, at } = this.programs[name];
    gl.useProgram(program);
    gl.bindFramebuffer(gl.FRAMEBUFFER, to ? to.fb : null);
    gl.viewport(0, 0, to ? to.w : this.canvas.width, to ? to.h : this.canvas.height);
    let unit = 0;
    for (const key in at) {
      const { loc, type } = at[key], v = key === 'flipY' ? (to ? 0 : 1) : values[key];
      if (v === undefined) throw new Error(`${name} needs ${key}`);
      if (type === gl.SAMPLER_2D) { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, v); gl.uniform1i(loc, unit++); }
      else if (type === gl.FLOAT) gl.uniform1f(loc, v);
      else if (type === gl.INT || type === gl.BOOL) gl.uniform1i(loc, Number(v));
      else if (type === gl.FLOAT_VEC2) gl.uniform2fv(loc, v);
      else if (type === gl.FLOAT_VEC3) gl.uniform3fv(loc, v);
      else if (type === gl.FLOAT_VEC4) gl.uniform4fv(loc, v);
      else if (type === gl.FLOAT_MAT3) gl.uniformMatrix3fv(loc, true, v);
    }
    gl.activeTexture(gl.TEXTURE0);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  /** Puts a photo on the GPU. `photo` comes from photo.js. */
  upload(photo) {
    const gl = this.gl, { width: w, height: h } = photo;
    this.unload();
    const tex = gl.createTexture(), levels = Math.floor(Math.log2(Math.max(w, h))) + 1;
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    let mode;
    if (photo.half) {
      mode = 2;
      gl.texStorage2D(gl.TEXTURE_2D, levels, gl.RGBA16F, w, h);
      const rows = 256;
      const strip = new Uint16Array(w * rows * 4);
      for (let y = 0; y < h; y += rows) {
        const n = Math.min(rows, h - y);
        photo.half(strip, y, n);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, y, w, n, gl.RGBA, gl.HALF_FLOAT, strip);
      }
    } else {
      const space = 'unpackColorSpace' in gl ? 'display-p3' : 'srgb';
      if (space !== 'srgb') gl.unpackColorSpace = space;
      mode = space === 'srgb' ? 1 : 0;
      gl.texStorage2D(gl.TEXTURE_2D, levels, gl.RGBA8, w, h);
      // In pieces, because phones limit how big one canvas can be.
      const side = 2048, piece = document.createElement('canvas');
      const ctx = piece.getContext('2d', { colorSpace: space, willReadFrequently: false });
      for (let y = 0; y < h; y += side) for (let x = 0; x < w; x += side) {
        piece.width = Math.min(side, w - x); piece.height = Math.min(side, h - y);
        ctx.fillStyle = '#fff'; ctx.fillRect(0, 0, side, side);
        ctx.imageSmoothingQuality = 'high';
        ctx.drawImage(photo.image, -x, -y, w, h);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, x, y, gl.RGBA, gl.UNSIGNED_BYTE, piece);
      }
      piece.width = piece.height = 0;
    }
    gl.generateMipmap(gl.TEXTURE_2D);
    this.filter(gl.LINEAR_MIPMAP_LINEAR);
    const k = LOW / Math.max(w, h);
    this.photo = {
      tex, mode, w, h, eightBit: mode !== 2, gain: photo.half && !photo.base ? 1.4 : 1, punch: photo.half && !photo.base ? 0.25 : 0, base: photo.base || null,
      low: [Math.max(Math.round(w * Math.min(k, 1)), 1), Math.max(Math.round(h * Math.min(k, 1)), 1)],
      full: photo.full || [w, h],
    };
    if (this.photo.eightBit) {
      const [lw, lh] = this.photo.low;
      this.run('read', this.target('smooth', lw, lh), { photo: tex, mode, fromSRGB: SRGB_TO_P3 });
      this.soften('smooth', 2);
    }
    if (photo.base) this.loadTable(this.baseTex, [curve(photo.base)]);
    this.fitKey = null;
  }
  unload() { if (this.photo) { this.gl.deleteTexture(this.photo.tex); this.photo = null; } }

  soften(name, sigma) {
    const t = this.targets[name], u = this.target(name + '2', t.w, t.h);
    this.run('blur', u, { image: t.tex, dir: [1 / t.w, 0], sigma });
    this.run('blur', t, { image: u.tex, dir: [0, 1 / t.h], sigma });
  }

  /** Size of the finished photo in full-size pixels. */
  outputSize(s, crop = true) {
    const [w, h] = this.photo.full, f = s.quarterTurns % 2 ? [h, w] : [w, h];
    return crop ? [Math.max(Math.round(f[0] * s.crop.width), 1), Math.max(Math.round(f[1] * s.crop.height), 1)] : f;
  }

  /** Where a spot of the finished photo (0...1 from top left) comes from in the original. */
  source(s, crop, x, y) {
    if (crop) { x = s.crop.x + x * s.crop.width; y = s.crop.y + y * s.crop.height; }
    if (s.straighten) {
      const [w, h] = this.outputSize(s, false), a = s.straighten * Math.PI / 180, r = Math.max(w / h, h / w);
      const zoom = Math.cos(Math.abs(a)) + r * Math.sin(Math.abs(a));
      const px = (x - 0.5) * w / zoom, py = (y - 0.5) * h / zoom, c = Math.cos(a), n = Math.sin(a);
      x = (px * c + py * n) / w + 0.5; y = (py * c - px * n) / h + 0.5;
    }
    if (s.flipped) x = 1 - x;
    for (let i = 0; i < s.quarterTurns; i++) [x, y] = [y, 1 - x];
    return [x, y];
  }

  balanceValues(s) {
    const p = this.photo, wb = balanceMatrix(s.whiteBalance), gain = 2 ** s.exposure * p.gain;
    return {
      photo: p.tex, mode: p.mode, fromSRGB: SRGB_TO_P3, toSRGB: P3_TO_SRGB, fromVGamut: VGAMUT_TO_P3,
      smoothed: p.eightBit ? this.targets.smooth.tex : null, eightBit: p.eightBit, vlog: s.vlog, wb, gain,
      brightest: Math.max(...apply(wb, [1, 1, 1])) * gain * (s.vlog ? 46 : 1), punch: s.vlog ? 0.25 : p.punch,
      useBase: !!p.base && !s.vlog, base: p.base ? this.baseTex : null,
    };
  }

  /**
   * Draws part of the finished photo. `long` is the long edge of the whole finished photo in pixels,
   * `view` the part to draw (0...1), and `to` where to draw it: a target name, or null for the canvas.
   */
  render(s, { long, crop = true, view = FULL, to = null, exact = null, wide = this.wide }) {
    const p = this.photo, size = this.outputSize(s, crop);
    const scale = exact ? exact[0] / size[0] : Math.min(long / Math.max(...size), 1);
    const out = exact || size.map(v => Math.max(Math.round(v * scale), 1));
    const w = Math.max(Math.round(out[0] * view[2]), 1), h = Math.max(Math.round(out[1] * view[3]), 1);

    // The part of the original this needs, with some room for sharpening and noise reduction.
    const corner = (x, y) => this.source(s, crop, view[0] + x * view[2], view[1] + y * view[3]);
    const pts = [corner(0, 0), corner(1, 0), corner(0, 1), corner(1, 1)];
    const sw = Math.max(Math.round(p.full[0] * scale), 1), sh = Math.max(Math.round(p.full[1] * scale), 1);
    const span = (i, n) => {
      const v = pts.map(q => q[i] * n), a = Math.max(Math.floor(Math.min(...v)) - 10, 0);
      return [a, Math.min(Math.ceil(Math.max(...v)) + 10, n) - a];
    };
    const [rx, rw] = span(0, sw), [ry, rh] = span(1, sh), region = [rx / sw, ry / sh, rw / sw, rh / sh];

    const balance = this.balanceValues(s), tag = to === 'tile' ? 'Tile' : '';
    let a = this.target('a' + tag, rw, rh), b = this.target('b' + tag, rw, rh);
    this.run('balance', a, { ...balance, region });
    if (s.noiseReduction > 0) for (const step of [1, 2]) {
      const k = Math.max(step * Math.min(scale * 1.3, 1.3), 0.7);
      this.run('denoise', b, { image: a.tex, px: [k / rw, k / rh], amount: s.noiseReduction / 100 * Math.min(0.35 + scale, 1) });
      [a, b] = [b, a];
    }

    const useTone = ['contrast', 'highlights', 'shadows', 'whites', 'blacks', 'clarity'].some(k => s[k]);
    if (useTone) this.fit(balance);
    const useCurves = !same(s.curves, neutral.curves);
    if (useCurves) this.loadCurves(s.curves);
    const g = s.grade, wheels = {};
    for (const [key, name] of [['wheelS', 'shadows'], ['wheelM', 'midtones'], ['wheelH', 'highlights']])
      wheels[key] = [...wheelTint(g[name].hue).map(v => v * g[name].amount / 100 * 0.35), g[name].luminance / 100];
    this.run('look', b, {
      image: a.tex, fitted: useTone ? this.targets.fit.tex : null, curves: useCurves ? this.curveTex : null, region,
      light: [s.contrast, s.highlights, s.shadows, s.clarity].map(v => v / 100), ends: [s.whites / 100, s.blacks / 100],
      bands: s.bands.flatMap(v => [v.hue / 100, v.saturation / 100, v.luminance / 100]),
      vibrance: s.vibrance / 100, saturation: s.saturation / 100, ...wheels, reach: [g.blending / 100, g.balance / 100],
      useTone, useCurves, useColor: !!(s.vibrance || s.saturation) || !same(s.bands, neutral.bands), useGrade: !same(g, neutral.grade),
    });

    const o = this.source(s, crop, 0, 0), x = this.source(s, crop, 1, 0), y = this.source(s, crop, 0, 1);
    let dest = null;
    if (to) dest = this.target(to, w, h, true);
    else if (this.canvas.width !== w || this.canvas.height !== h) { this.canvas.width = w; this.canvas.height = h; }
    const r = Math.max(1.2 * scale, 0.6);
    this.run('finish', dest, {
      image: b.tex, region, view, size: out, offset: [Math.round(view[0] * out[0]), Math.round(view[1] * out[1])],
      place: [x[0] - o[0], y[0] - o[0], o[0], x[1] - o[1], y[1] - o[1], o[1], 0, 0, 1], toSRGB: P3_TO_SRGB, wide,
      sharpen: s.sharpening / 100 * 1.5 * Math.min(scale * 1.5, 1), px: [r / rw, r / rh], vignette: s.vignette / 100, scale,
      grain: [s.grainAmount / 100, Math.max(...p.full) / 3000 * (0.8 + s.grainSize / 100 * 2.4), s.grainRoughness / 100],
    });
    return dest || { w, h };
  }

  fit(balance) {
    const key = JSON.stringify([balance.wb, balance.gain, balance.vlog]);
    if (key === this.fitKey) return;
    this.fitKey = key;
    const [w, h] = this.photo.low, long = Math.max(w, h), sigma = Math.max(long * 0.008, 1.5);
    this.run('balance', this.target('low', w, h), { ...balance, region: FULL });
    this.run('mask', this.target('luma', w, h), { image: this.targets.low.tex });
    this.soften('luma', sigma);
    this.run('fit', this.target('fit', w, h), { image: this.targets.luma.tex });
    this.soften('fit', sigma);
  }

  loadCurves(c) {
    const key = JSON.stringify(c);
    if (key === this.curveKey) return;
    this.curveKey = key;
    const all = curve(c.rgb);
    this.loadTable(this.curveTex, [c.red, c.green, c.blue].map(curve).map(f => x => all(f(x))));
  }
  loadTable(tex, functions) {
    const gl = this.gl, data = new Float32Array(1024 * 4);
    for (let i = 0; i < 1024; i++) for (let k = 0; k < 3; k++) data[i * 4 + k] = (functions[k] || functions[0])(i / 1023);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, 1024, 1, 0, gl.RGBA, gl.FLOAT, data);
    this.filter(gl.LINEAR);
  }

  read(t) {
    const gl = this.gl, data = new Uint8Array(t.w * t.h * 4);
    gl.bindFramebuffer(gl.FRAMEBUFFER, t.fb);
    gl.readPixels(0, 0, t.w, t.h, gl.RGBA, gl.UNSIGNED_BYTE, data);
    return data;
  }

  histogram(s, crop = true) {
    const data = this.read(this.render(s, { long: 256, crop, to: 'small' })), bins = [0, 1, 2, 3].map(() => new Float32Array(256));
    for (let i = 0; i < data.length; i += 4) {
      const [r, g, b] = [data[i], data[i + 1], data[i + 2]];
      bins[0][r]++; bins[1][g]++; bins[2][b]++; bins[3][Math.min(Math.round(r * 0.229 + g * 0.692 + b * 0.079), 255)]++;
    }
    return bins;
  }

  /** The white balance that makes a spot of the finished photo neutral grey. */
  pick(s, crop, x, y) {
    // Seen without the edits that change color, small enough that each pixel is an average.
    const plain = { ...defaults(), vlog: s.vlog, quarterTurns: s.quarterTurns, flipped: s.flipped, straighten: s.straighten, crop: s.crop };
    const t = this.render(plain, { long: 512, crop, to: 'small', wide: true }), data = this.read(t), sum = [0, 0, 0];
    const cx = Math.round(x * t.w), cy = Math.round(y * t.h);
    for (let j = -2; j <= 2; j++) for (let i = -2; i <= 2; i++) {
      const k = (Math.min(Math.max(cy + j, 0), t.h - 1) * t.w + Math.min(Math.max(cx + i, 0), t.w - 1)) * 4;
      for (let c = 0; c < 3; c++) { const v = data[k + c] / 255; sum[c] += v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }
    }
    return neutralize(sum.map(v => v / 25));
  }
}
