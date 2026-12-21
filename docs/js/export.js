// Frames and saving. The photo is drawn and written in strips, so size is not limited by canvases.
import { describe, exifBlock } from './photo.js';

export const PAPERS = { White: [255, 255, 255], Cream: [249, 246, 238], Sage: [216, 225, 208], Black: [15, 15, 15] };
export const frameDefaults = { style: 'None', paper: 'White', width: 6, caption: '', camera: false };

/** Frame measurements for a photo of this size, in the same units. Matches Frame.swift. */
export function layout([w, h], frame, details) {
  if (frame.style === 'None') return { w, h, x: 0, y: 0, pw: w, ph: h, bottom: 0, lines: [] };
  const short = Math.min(w, h), side = Math.round(short * frame.width / 100), d = describe(details || {}), lines = [];
  if (frame.style === 'Polaroid' && frame.caption.trim()) lines.push({ text: frame.caption.trim(), size: side * 1.0 });
  if (frame.camera) for (const text of [d.camera, d.settings]) if (text) lines.push({ text, size: short * 0.026 });
  const words = lines.reduce((a, l) => a + l.size * 1.5, 0);
  const bottom = Math.round(Math.max(side * (frame.style === 'Polaroid' ? 3.8 : 1), words ? words + side * 0.9 : 0));
  return { w: w + 2 * side, h: h + side + bottom, x: side, y: side, pw: w, ph: h, bottom, lines };
}

/** Writes the caption and camera settings into the space below the photo. */
export function drawWords(ctx, l, paper, top) {
  const total = l.lines.reduce((a, v) => a + v.size * 1.5, 0);
  let y = top + (l.bottom - total) / 2;
  ctx.fillStyle = paper === 'Black' ? '#ebebeb' : '#333';
  ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
  for (const v of l.lines) {
    let size = v.size; const font = s => `${s}px -apple-system, system-ui, "Helvetica Neue", Arial, sans-serif`;
    ctx.font = font(size);
    const wide = ctx.measureText(v.text).width, most = l.pw * 0.94;
    if (wide > most) { size *= most / wide; ctx.font = font(size); }
    ctx.fillText(v.text, l.w / 2, y + v.size * 0.75);
    y += v.size * 1.5;
  }
}

export async function saveJPEG(engine, settings, { frame, details, long, onProgress }) {
  const size = engine.outputSize(settings), whole = layout(size, frame, details);
  const k = long ? Math.min(long / Math.max(whole.w, whole.h), 1) : 1;
  const photo = size.map(v => Math.max(Math.round(v * k), 1)), l = layout(photo, frame, details), paper = PAPERS[frame.paper];

  let words = null;
  if (l.lines.length) {
    const c = document.createElement('canvas'); c.width = l.w; c.height = l.bottom;
    const ctx = c.getContext('2d');
    ctx.fillStyle = `rgb(${paper})`; ctx.fillRect(0, 0, l.w, l.bottom);
    drawWords(ctx, l, frame.paper, 0);
    words = ctx.getImageData(0, 0, l.w, l.bottom).data;
    c.width = c.height = 0;
  }

  const worker = new Worker(new URL('./jpeg-worker.js', import.meta.url));
  const reply = () => new Promise((resolve, reject) => {
    worker.onmessage = e => resolve(e.data);
    worker.onerror = e => reject(new Error(e.message || 'The photo could not be saved.'));
  });
  try {
    worker.postMessage({ start: { width: l.w, height: l.h, quality: 100, exif: exifBlock(details || {}) } });
    const rows = 256, solid = new Uint8ClampedArray([...paper, 255]);
    for (let y = 0; y < l.h; y += rows) {
      const n = Math.min(rows, l.h - y), strip = new Uint8Array(l.w * n * 4);
      if (frame.style !== 'None') new Uint32Array(strip.buffer).fill(new Uint32Array(solid.buffer)[0]);
      const from = Math.max(y, l.y), to = Math.min(y + n, l.y + l.ph);
      if (to > from) {
        const t = engine.render(settings, { exact: photo, view: [0, (from - l.y) / l.ph, 1, (to - from) / l.ph], to: 'tile', wide: false });
        const data = engine.read(t);
        if (l.w === l.pw) strip.set(data, (from - y) * l.w * 4);
        else for (let r = 0; r < to - from; r++) strip.set(data.subarray(r * l.pw * 4, (r + 1) * l.pw * 4), ((from - y + r) * l.w + l.x) * 4);
      }
      if (words) {
        const start = l.h - l.bottom, a = Math.max(y, start);
        if (a < y + n) strip.set(words.subarray((a - start) * l.w * 4, (y + n - start) * l.w * 4), (a - y) * l.w * 4);
      }
      const done = reply();
      worker.postMessage({ rows: n, data: strip.buffer }, [strip.buffer]);
      await done;
      onProgress?.((y + n) / l.h);
    }
    const last = reply();
    worker.postMessage({ end: true });
    return { blob: (await last).blob, width: l.w, height: l.h };
  } finally {
    worker.terminate();
    engine.drop('tile', 'aTile', 'bTile');
  }
}
