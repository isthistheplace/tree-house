// Opens photo files. JPEG, HEIC and PNG go through the browser; RAW files through LibRaw.

const RAW = /\.(rw2|raw|dng|arw|nef|cr2|cr3|raf|orf|pef|srw)$/i;
export const isRaw = name => RAW.test(name);
/** Bigger photos are reduced to this many pixels, so the phone does not run out of memory. */
const MOST_PIXELS = 26e6;

export async function openPhoto(file, name, { full = false, maxSize = 8192 } = {}) {
  return isRaw(name) ? openRaw(file, full) : openImage(file, maxSize);
}

async function openImage(file, maxSize) {
  const url = URL.createObjectURL(file), image = new Image();
  image.src = url;
  try { await image.decode(); } catch {
    URL.revokeObjectURL(url);
    throw new Error('This file could not be opened as a photo.');
  }
  const w = image.naturalWidth, h = image.naturalHeight;
  const k = Math.min(1, Math.sqrt(MOST_PIXELS / (w * h)), maxSize / Math.max(w, h));
  return { image, width: Math.round(w * k), height: Math.round(h * k), close: () => URL.revokeObjectURL(url) };
}

/** One worker per file. Closing it is the only way to hand its memory back. */
async function rawWorker(file, work) {
  const worker = new Worker(new URL('../vendor/libraw/worker.js', import.meta.url), { type: 'module' });
  const waiting = new Map(); let next = 0, dead = null;
  const fail = e => { dead = new Error(e?.message || 'The RAW reader could not start.'); for (const w of waiting.values()) w.reject(dead); waiting.clear(); };
  worker.onerror = fail;
  worker.onmessage = ({ data }) => {
    const w = waiting.get(data.id); waiting.delete(data.id);
    if (w) data.error ? w.reject(new Error(data.error)) : w.resolve(data.out);
  };
  const call = (fn, ...args) => new Promise((resolve, reject) => {
    if (dead) return reject(dead);
    const id = next++; waiting.set(id, { resolve, reject });
    worker.postMessage({ id, fn, args }, args.filter(ArrayBuffer.isView).map(a => a.buffer));
  });
  try { return await work(call, new Uint8Array(await file.arrayBuffer())); } finally { worker.terminate(); }
}

async function openRaw(file, full) {
  let out, thumb;
  try {
    await rawWorker(file, async (call, bytes) => {
      // Linear 16-bit Display P3 with the camera's own white balance.
      await call('open', bytes, {
        halfSize: !full, outputBps: 16, outputColor: 7, gamm: [1, 1], noAutoBright: true, useCameraWb: true, userQual: 3, highlight: 0,
      });
      const meta = await call('metadata', false);
      thumb = await call('thumbnailData').catch(() => null);
      out = await call('imageData');
      if (!out?.data?.length) throw new Error('no picture inside');
      out.fullSize = [meta.width, meta.height];
    });
  } catch (e) {
    throw new Error(full ? 'The phone ran out of memory for the full-size RAW.' : `This RAW file could not be read (${e.message}).`);
  }
  if (!out?.data?.length) throw new Error('This RAW file could not be read.');
  const { width: w, height: h } = out, data = out.data instanceof Uint16Array ? out.data : new Uint16Array(out.data.buffer, out.data.byteOffset, w * h * 3);
  const f = out.fullSize, turned = (f[0] > f[1]) !== (w > h);
  // High-resolution shots (96 MP) are kept at half size; the whole thing does not fit in a phone's memory.
  const huge = f[0] * f[1] > 60e6, size = full || huge ? [w, h] : (turned ? [f[1], f[0]] : f);
  return {
    width: w, height: h, full: size, more: !full && !huge, base: await matchPreview(data, w, h, thumb),
    half(strip, y, rows) {
      const table = halves();
      for (let i = y * w * 3, o = 0, end = (y + rows) * w * 3; i < end; i += 3, o += 4) {
        strip[o] = table[data[i]]; strip[o + 1] = table[data[i + 1]]; strip[o + 2] = table[data[i + 2]]; strip[o + 3] = 0x3c00;
      }
    },
    close() {},
  };
}

let table;
/** 16-bit whole numbers as half floats, which is what the GPU takes. */
function halves() {
  if (table) return table;
  table = new Uint16Array(65536);
  for (let i = 1; i < 65536; i++) {
    const v = i / 65535, e = Math.max(Math.floor(Math.log2(v)), -14), m = Math.round(v / 2 ** e * 1024);
    table[i] = v < 2 ** -14 ? Math.round(v * 2 ** 24) : ((e + 15) << 10) + (m - 1024);
  }
  return table;
}

/**
 * RAW data has no look of its own. Compare it with the picture the camera stored in the file and
 * return tone curve points (gamma 2.2) that bring one to the other, so a photo opens looking the way
 * it did on the back of the camera. Returns null if there is no useful picture to compare with.
 */
async function matchPreview(data, w, h, thumb) {
  try {
    const bitmap = await createImageBitmap(new Blob([thumb.data], { type: 'image/jpeg' })), n = 96;
    const c = document.createElement('canvas'); c.width = c.height = n;
    const ctx = c.getContext('2d'); ctx.imageSmoothingQuality = 'high'; ctx.drawImage(bitmap, 0, 0, n, n); bitmap.close();
    const px = ctx.getImageData(0, 0, n, n).data, seen = [], raw = [], gamma = v => Math.min(v, 1) ** (1 / 2.2);
    const lin = v => (v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
    for (let i = 0; i < px.length; i += 4) seen.push(gamma(0.2126 * lin(px[i]) + 0.7152 * lin(px[i + 1]) + 0.0722 * lin(px[i + 2])));
    for (let j = 0; j < n; j++) for (let i = 0; i < n; i++) {
      let sum = 0;
      for (let b = 0; b < 4; b++) for (let a = 0; a < 4; a++) {
        const k = (Math.floor((j + (b + 0.5) / 4) * h / n) * w + Math.floor((i + (a + 0.5) / 4) * w / n)) * 3;
        sum += 0.229 * data[k] + 0.692 * data[k + 1] + 0.079 * data[k + 2];
      }
      raw.push(gamma(sum / 16 / 65535));
    }
    for (const a of [seen, raw]) a.sort((x, y) => x - y);
    const at = (a, q) => a[Math.floor(q * (a.length - 1))];
    // Fog, plain subjects and V-Log previews say little about contrast, so only match the middle.
    const flat = at(seen, 0.98) - at(seen, 0.02) < 0.35;
    const points = [{ x: 0, y: 0 }];
    for (const q of flat ? [0.5] : [0.04, 0.2, 0.5, 0.8, 0.96]) {
      const p = { x: at(raw, q), y: at(seen, q) }, last = points.at(-1);
      if (p.x > last.x + 0.04 && p.y > last.y + 0.01 && p.x < 0.95 && p.y < 0.97) points.push(p);
    }
    return points.length > 1 ? [...points, { x: 1, y: 1 }] : null;
  } catch { return null; }
}

// Camera details

const TAGS = { 0x010f: 'make', 0x0110: 'model', 0x829a: 'exposure', 0x829d: 'aperture', 0x8827: 'iso', 0x9003: 'taken', 0x920a: 'focal', 0xa434: 'lens' };

/** How the photo was taken, from the EXIF data in a JPEG or RAW file. Never reads the location. */
export async function shotDetails(file) {
  try {
    const v = new DataView(await file.slice(0, 256 * 1024).arrayBuffer());
    let base = 0;
    if (v.getUint16(0) === 0xffd8) {
      let p = 2; base = -1;
      while (p < v.byteLength - 10 && v.getUint8(p) === 0xff) {
        if (v.getUint8(p + 1) === 0xe1 && v.getUint32(p + 4) === 0x45786966) { base = p + 10; break; }
        p += 2 + v.getUint16(p + 2);
      }
      if (base < 0) return {};
    }
    const order = v.getUint16(base), le = order === 0x4949;
    if (!le && order !== 0x4d4d) return {};
    const out = {}, u16 = o => v.getUint16(base + o, le), u32 = o => v.getUint32(base + o, le);
    const read = dir => {
      for (let i = 0, n = u16(dir); i < n; i++) {
        const e = dir + 2 + i * 12, tag = u16(e), type = u16(e + 2), count = u32(e + 4), key = TAGS[tag];
        if (tag === 0x8769) { read(u32(e + 8)); continue; }
        if (!key) continue;
        if (type === 2) {
          const at = count > 4 ? u32(e + 8) : e + 8; let s = '';
          for (let k = 0; k < Math.min(count, 100); k++) { const c = v.getUint8(base + at + k); if (!c) break; s += String.fromCharCode(c); }
          if (s.trim()) out[key] = s.trim();
        } else if (type === 5) { const at = u32(e + 8), d = u32(at + 4); if (d) out[key] = u32(at) / d; }
        else if (type === 3) out[key] = u16(e + 8);
        else if (type === 4) out[key] = u32(e + 8);
      }
    };
    read(u32(4));
    return out;
  } catch { return {}; }
}

export function describe(d) {
  const short = v => String(Math.round(v * 10) / 10), out = {};
  if (d.model) {
    const make = (d.make || '').split(' ')[0], name = make === make.toUpperCase() && make.length > 4 ? make[0] + make.slice(1).toLowerCase() : make;
    out.camera = name && !d.model.toLowerCase().startsWith(name.toLowerCase()) ? `${name} ${d.model}` : d.model;
  }
  out.settings = [
    d.focal && `${short(d.focal)} mm`, d.aperture && `f/${short(d.aperture)}`,
    d.exposure && (d.exposure < 0.3 ? `1/${Math.round(1 / d.exposure)} s` : `${short(d.exposure)} s`), d.iso && `ISO ${d.iso}`,
  ].filter(Boolean).join('  ·  ');
  return out;
}

/** The same details as an EXIF block for the saved JPEG. */
export function exifBlock(d) {
  const text = s => { const b = new TextEncoder().encode(s + '\0'); return { type: 2, count: b.length, bytes: b }; };
  const ratio = n => { const den = n < 1 ? 1e6 : 1000, b = new Uint8Array(8), v = new DataView(b.buffer); v.setUint32(0, Math.round(n * den)); v.setUint32(4, den); return { type: 5, count: 1, bytes: b }; };
  const short = n => ({ type: 3, count: 1, bytes: new Uint8Array([n >> 8, n & 255, 0, 0]) });
  const first = [[0x010f, d.make && text(d.make)], [0x0110, d.model && text(d.model)], [0x0112, short(1)], [0x0131, text('Tree House')]].filter(e => e[1]);
  const second = [[0x829a, d.exposure && ratio(d.exposure)], [0x829d, d.aperture && ratio(d.aperture)], [0x8827, d.iso && d.iso < 65536 && short(d.iso)],
    [0x9003, d.taken && text(d.taken)], [0x920a, d.focal && ratio(d.focal)], [0xa434, d.lens && text(d.lens)]].filter(e => e[1]);
  const buf = new Uint8Array(4096), v = new DataView(buf.buffer);
  buf.set([0x4d, 0x4d, 0, 42, 0, 0, 0, 8]);
  const write = (at, entries, link) => {
    const n = entries.length + (link ? 1 : 0); let free = at + 2 + n * 12 + 4, e = at + 2;
    v.setUint16(at, n);
    for (const [tag, f] of entries) {
      v.setUint16(e, tag); v.setUint16(e + 2, f.type); v.setUint32(e + 4, f.count);
      if (f.bytes.length <= 4) buf.set(f.bytes, e + 8); else { v.setUint32(e + 8, free); buf.set(f.bytes.subarray(0, 400), free); free += f.bytes.length + (f.bytes.length & 1); }
      e += 12;
    }
    if (link) { v.setUint16(e, 0x8769); v.setUint16(e + 2, 4); v.setUint32(e + 4, 1); v.setUint32(e + 8, free); }
    return free;
  };
  let end = write(8, first, second.length > 0);
  if (second.length) end = write(end, second, false);
  return buf.slice(0, end);
}
