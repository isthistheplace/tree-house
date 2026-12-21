import { Engine } from './engine.js';
import { openPhoto, shotDetails, describe, isRaw } from './photo.js';
import { BANDS, GEOMETRY, GROUPS, copy, complete, curve, defaults, dragCrop, fitCrop, flip, look, rotate, same } from './settings.js';
import { choices, colorWheel, el, icon, slider } from './controls.js';
import { drawWords, frameDefaults, layout, PAPERS, saveJPEG } from './export.js';
import * as store from './store.js';
import { samplePhoto } from './sample.js';

const $ = id => document.getElementById(id), standard = defaults();
const keep = { // small choices that last between visits
  get(k, other) { try { return JSON.parse(localStorage.getItem('th-' + k)) ?? other; } catch { return other; } },
  set(k, v) { try { localStorage.setItem('th-' + k, JSON.stringify(v)); } catch { /* private browsing */ } },
};
let engine, photo = null, record = null, settings = defaults();
let past = [], future = [], saved = copy(settings), tab = 'light', picking = false, showBefore = false, bandIndex = 0, wheelName = 'midtones', channel = 'rgb';
let clipboard = keep.get('clipboard', null), histogramMode = keep.get('histogram', 'brightness'), ratioName = 'Free', busy = false;
const view = { scale: 1, x: 0, y: 0, w: 0, h: 0 };

// Drawing

const cropping = () => tab === 'crop' && !showBefore;
const shown = () => {
  if (!showBefore) return settings;
  const s = defaults(); for (const k of [...GEOMETRY, 'vlog']) s[k] = settings[k];
  return s;
};
let frame = 0, settle = 0;
/** Draws at once, in half detail while a finger is moving, then sharp when it rests. */
function draw(fast = false) {
  if (!photo) return;
  if (!frame) frame = requestAnimationFrame(() => { frame = 0; paint(fast); });
  clearTimeout(settle);
  if (fast) $('detail').hidden = true;
  settle = setTimeout(sharpen, fast ? 220 : 60);
}
function paint(fast) {
  if (!photo || busy) return;
  engine.render(shown(), { long: fast ? 1100 : 2048, crop: !cropping() });
  place();
}
function sharpen() {
  if (!photo || busy) return;
  paint(false); drawDetail(); drawHistogram();
}
/** When zoomed in, a second picture covers just the visible part, in full detail. */
function drawDetail() {
  const d = $('detail'), stage = $('stage'), size = engine.outputSize(settings, !cropping());
  d.hidden = true;
  const wanted = view.w * view.scale * Math.min(devicePixelRatio || 1, 3), long = wanted * Math.max(size[0], size[1]) / size[0];
  if (view.scale < 1.2 || long <= 2048 || Math.max(...size) <= 2048) return;
  const left = Math.max(-view.x / view.scale / view.w, 0), top = Math.max(-view.y / view.scale / view.h, 0);
  const right = Math.min((stage.clientWidth - view.x) / view.scale / view.w, 1), bottom = Math.min((stage.clientHeight - view.y) / view.scale / view.h, 1);
  if (right <= left || bottom <= top) return;
  const part = [left, top, right - left, bottom - top], cap = Math.min(long, 2400 / Math.max(part[2] * size[0], part[3] * size[1]) * Math.max(...size));
  engine.render(shown(), { long: cap, crop: !cropping(), view: part });
  d.width = engine.canvas.width; d.height = engine.canvas.height;
  d.getContext('2d', { colorSpace: engine.wide ? 'display-p3' : 'srgb' }).drawImage(engine.canvas, 0, 0);
  Object.assign(d.style, { left: left * view.w + 'px', top: top * view.h + 'px', width: part[2] * view.w + 'px', height: part[3] * view.h + 'px' });
  d.hidden = false;
  engine.render(shown(), { long: 2048, crop: !cropping() });
}
function drawHistogram() {
  const c = $('histogram'), ctx = c.getContext('2d'), bins = engine.histogram(shown(), !cropping());
  const lines = histogramMode === 'color' ? [[bins[0], '#ff5a4d'], [bins[1], '#4fd06a'], [bins[2], '#5b8cff']] : [[bins[3], '#cfe6d5']];
  const peak = Math.max(...lines.flatMap(([b]) => [...b.slice(2, 254)]), 1);
  ctx.clearRect(0, 0, c.width, c.height); ctx.globalCompositeOperation = 'lighter';
  for (const [b, color] of lines) {
    ctx.fillStyle = color; ctx.globalAlpha = histogramMode === 'color' ? 0.75 : 0.9; ctx.beginPath(); ctx.moveTo(0, c.height);
    for (let i = 0; i < 256; i++) {
      const v = (b[Math.max(i - 1, 0)] + b[i] * 2 + b[Math.min(i + 1, 255)]) / 4;
      ctx.lineTo(i / 255 * c.width, c.height - Math.min(v / peak, 1) * (c.height - 6));
    }
    ctx.lineTo(c.width, c.height); ctx.fill();
  }
}

/** Fits the photo in the space available and applies zoom. */
function place() {
  const stage = $('stage'), W = stage.clientWidth, H = stage.clientHeight, pad = cropping() ? 26 : 0;
  const [w, h] = engine.outputSize(settings, !cropping()), k = Math.min((W - pad * 2) / w, (H - pad * 2) / h);
  view.w = w * k; view.h = h * k;
  if (cropping()) view.scale = 1;
  const fit = (pos, size, room) => size <= room ? (room - size) / 2 : Math.min(Math.max(pos, room - size), 0);
  view.x = fit(view.x, view.w * view.scale, W); view.y = fit(view.y, view.h * view.scale, H);
  Object.assign($('view').style, { width: view.w + 'px', height: view.h + 'px', transform: `translate(${view.x}px, ${view.y}px) scale(${view.scale})` });
  drawCropBox();
}
function zoom(to, cx, cy) {
  to = Math.min(Math.max(to, 1), 12);
  view.x = cx - (cx - view.x) * to / view.scale; view.y = cy - (cy - view.y) * to / view.scale; view.scale = to;
}

let noteTimer = 0;
function note(text, stay = false) {
  $('note').textContent = text; $('note').hidden = !text; clearTimeout(noteTimer);
  if (text && !stay) noteTimer = setTimeout(() => { $('note').hidden = true; }, 3200);
}
function working(text) { busy = !!text; $('busy').hidden = !text; $('busy').lastChild.textContent = text || ''; }

// Changes

function edit(change, fast = true) { change(settings); draw(fast); markTabs(); }
function commit() {
  if (same(settings, saved)) return;
  past.push(saved); if (past.length > 100) past.shift();
  future = []; saved = copy(settings); after();
}
function change(work) { work(settings); commit(); draw(); build(); }
function step(from, to) {
  if (!from.length) return;
  to.push(copy(settings)); settings = from.pop(); saved = copy(settings); after(); draw(); build();
}
function after() { $('undo').disabled = !past.length; $('redo').disabled = !future.length; markTabs(); saveSoon(); }

let saveTimer = 0;
function saveSoon() { clearTimeout(saveTimer); saveTimer = setTimeout(saveNow, 500); }
async function saveNow() {
  clearTimeout(saveTimer);
  if (!record || !photo) return;
  const r = record;
  r.settings = copy(settings); r.time = Date.now(); r.thumb = thumbnail() || r.thumb;
  if (!await store.put('photos', r)) warnStorage();
}
function warnStorage() { note('This browser isn’t keeping photos, so save your picture before you close the page.'); }
function thumbnail() {
  if (busy) return null;
  engine.render(settings, { long: 1100 });
  const c = document.createElement('canvas'), k = 160 / Math.min(engine.canvas.width, engine.canvas.height);
  c.width = c.height = 160;
  const w = engine.canvas.width * k, h = engine.canvas.height * k;
  c.getContext('2d').drawImage(engine.canvas, (160 - w) / 2, (160 - h) / 2, w, h);
  paint(false);
  return c.toDataURL('image/jpeg', 0.8);
}
document.addEventListener('visibilitychange', () => { if (document.hidden) saveNow(); });

// Opening

async function add(files) {
  let first = null;
  for (const file of files) {
    const r = { id: crypto.randomUUID?.() || String(Math.random()), name: file.name, file, settings: defaults(), details: await shotDetails(file), time: Date.now(), thumb: '' };
    if (!first) first = r; else if (!await store.put('photos', r)) warnStorage();
  }
  if (first) await open(first);
}
async function open(r) {
  if (busy) return;
  if (photo) await saveNow();
  $('welcome').hidden = true;
  working(isRaw(r.name) ? 'Developing RAW…' : 'Opening…');
  let next;
  try {
    next = await openPhoto(r.file, r.name, { maxSize: engine.maxSize });
    engine.upload(next);
  } catch (e) {
    working(''); next?.close();
    if (!photo) $('welcome').hidden = false; else if (record) engine.upload(photo);
    note(/heic|heif/i.test(r.name) ? 'This browser can’t open HEIC photos. A JPEG copy will work.' : e.message);
    return;
  }
  photo?.close(); photo = next; record = r;
  settings = complete(r.settings); saved = copy(settings); past = []; future = [];
  Object.assign(view, { scale: 1, x: 0, y: 0 }); picking = false; ratioName = 'Free';
  $('title').textContent = r.name;
  for (const id of ['view', 'histogram', 'before', 'panel', 'tabs']) $(id).hidden = false;
  $('exportButton').disabled = false;
  working('');
  keep.set('last', r.id);
  build(); after(); draw();
}
function choose() { $('file').value = ''; $('file').click(); }
$('file').addEventListener('change', e => { closeSheets(); add([...e.target.files]); });
$('openFirst').onclick = choose;
$('openSample').onclick = async () => add([await samplePhoto()]);
addEventListener('dragover', e => e.preventDefault());
addEventListener('drop', e => { e.preventDefault(); if (e.dataTransfer.files.length) add([...e.dataTransfer.files]); });

// Panels

const TABS = [['light', 'Light'], ['color', 'Color'], ['curves', 'Curves'], ['wheels', 'Wheels'], ['mixer', 'Mixer'], ['effects', 'Effects'], ['detail', 'Detail'], ['crop', 'Crop'], ['presets', 'Presets']];
const TAB_KEYS = {
  light: [...GROUPS.light, 'vlog'], color: ['whiteBalance', 'vibrance', 'saturation'], curves: ['curves'], wheels: ['grade'],
  mixer: ['bands'], effects: GROUPS.effects, detail: GROUPS.detail, crop: GEOMETRY, presets: [],
};
for (const [id, name] of TABS) $('tabs').append(el('button', { type: 'button', 'data-tab': id, onclick: () => { tab = id; picking = false; note(''); view.scale = id === 'crop' ? 1 : view.scale; build(); draw(); $('panel').scrollTop = 0; } }, icon(id), name));
const isChanged = id => TAB_KEYS[id].some(k => !same(settings[k], standard[k]));
function markTabs() {
  for (const b of $('tabs').children) { b.setAttribute('aria-pressed', String(b.dataset.tab === tab)); b.classList.toggle('changed', isChanged(b.dataset.tab)); }
}

const signed = v => v > 0 ? `+${v}` : `${v}`;
/** A slider for one number, found by its path in the settings. */
function adjust(name, path, options = {}) {
  const keys = path.split('.'), last = keys.pop(), at = s => keys.reduce((o, k) => o[k], s);
  return slider({ name, neutral: at(standard)[last], show: options.min === 0 ? String : signed, ...options, get: () => at(settings)[last], set: v => edit(s => { at(s)[last] = v; }), commit });
}
const resetButton = id => el('button', { class: 'reset', onclick: () => change(s => { for (const k of TAB_KEYS[id]) s[k] = copy(standard[k]); }) }, 'Reset');

const PANELS = {
  light: () => [
    adjust('Exposure', 'exposure', { min: -5, max: 5, step: 0.05, show: v => (v > 0 ? '+' : '') + v.toFixed(2) }),
    adjust('Contrast', 'contrast'), adjust('Highlights', 'highlights'), adjust('Shadows', 'shadows'), adjust('Whites', 'whites'), adjust('Blacks', 'blacks'),
    el('label', { class: 'check' }, el('input', { type: 'checkbox', id: 'vlog', checked: settings.vlog, onchange: e => change(s => { s.vlog = e.target.checked; }) }),
      el('span', {}, 'Shot in V-Log', el('small', {}, 'Turns flat V-Log color into normal color, ready to grade.'))),
    resetButton('light'),
  ],
  color: () => [
    adjust('Temperature', 'whiteBalance.temperature', { min: 2000, max: 12000, step: 50, tint: '#6f9fe0, #e8e6e0 45%, #edbe62', show: v => `${v} K` }),
    adjust('Tint', 'whiteBalance.tint', { min: -150, max: 150, tint: '#69b56f, #e4e4e4, #d274c3' }),
    el('div', { class: 'row' }, el('button', { class: 'chip', 'aria-pressed': String(picking), onclick: () => { picking = !picking; note(picking ? 'Tap something that should be grey or white' : '', true); build(); } }, 'Pick a neutral spot')),
    adjust('Vibrance', 'vibrance'), adjust('Saturation', 'saturation'), resetButton('color'),
  ],
  curves: curvesPanel,
  wheels: () => {
    const name = { shadows: 'Shadows', midtones: 'Midtones', highlights: 'Highlights' };
    return [
      choices(Object.entries(name).map(([k, v]) => [v, k]), wheelName, v => { wheelName = v; build(); }, 'Tones'),
      el('div', { class: 'wheels' },
        colorWheel({ name: name[wheelName], wheel: () => settings.grade[wheelName], set: v => edit(s => { Object.assign(s.grade[wheelName], v); }), commit }),
        el('div', {}, adjust('Brightness', `grade.${wheelName}.luminance`), adjust('Blending', 'grade.blending', { min: 0 }), adjust('Balance', 'grade.balance'))),
      resetButton('wheels'),
    ];
  },
  mixer: () => {
    const [name, hue] = BANDS[bandIndex], c = d => `hsl(${hue + d} 70% 52%)`;
    return [
      el('div', { class: 'swatches', role: 'group', 'aria-label': 'Color to change' }, BANDS.map(([n, h], i) => el('button', { 'aria-label': n, 'aria-pressed': String(i === bandIndex), style: `--c: hsl(${h} 70% 52%)`, onclick: () => { bandIndex = i; build(); } }))),
      adjust(`${name} hue`, `bands.${bandIndex}.hue`, { tint: `${c(-30)}, ${c(0)}, ${c(30)}` }),
      adjust(`${name} saturation`, `bands.${bandIndex}.saturation`, { tint: `hsl(${hue} 4% 55%), ${c(0)}` }),
      adjust(`${name} brightness`, `bands.${bandIndex}.luminance`, { tint: `hsl(${hue} 60% 22%), ${c(0)}, hsl(${hue} 80% 82%)` }),
      resetButton('mixer'),
    ];
  },
  effects: () => [
    adjust('Clarity', 'clarity'), adjust('Vignette', 'vignette'), adjust('Grain', 'grainAmount', { min: 0 }),
    adjust('Grain size', 'grainSize', { min: 0 }), adjust('Grain roughness', 'grainRoughness', { min: 0 }), resetButton('effects'),
  ],
  detail: () => [
    adjust('Sharpening', 'sharpening', { min: 0 }), adjust('Noise reduction', 'noiseReduction', { min: 0 }),
    el('p', { class: 'small' }, 'Zoom in on the photo to judge these.'), resetButton('detail'),
  ],
  crop: cropPanel,
  presets: presetsPanel,
};
function build() {
  if (!photo) return;
  $('panel').replaceChildren(...PANELS[tab]());
  $('crop').hidden = !cropping(); markTabs();
}

function curvesPanel() {
  const NS = 'http://www.w3.org/2000/svg', S = 200, M = 12, colors = { rgb: 'var(--ink)', red: '#e0443a', green: '#2f9e4b', blue: '#3f73e0' };
  const svg = document.createElementNS(NS, 'svg');
  svg.id = 'curve'; svg.setAttribute('viewBox', `${-M} ${-M} ${S + M * 2} ${S + M * 2}`); svg.setAttribute('preserveAspectRatio', 'none'); svg.setAttribute('role', 'img'); svg.setAttribute('aria-label', 'Tone curve');
  const points = () => settings.curves[channel];
  let held = null, tapped = { time: 0, i: -1 };
  const paintCurve = () => {
    const f = curve(points()); let d = '';
    for (let i = 0; i <= 100; i++) d += `${i ? 'L' : 'M'}${i / 100 * S} ${(1 - f(i / 100)) * S}`;
    const k = svg.clientWidth && svg.clientHeight ? svg.clientHeight / svg.clientWidth : 1;
    svg.innerHTML = `<path d="M0 ${S / 4}H${S}M0 ${S / 2}H${S}M0 ${S * 0.75}H${S}M${S / 4} 0V${S}M${S / 2} 0V${S}M${S * 0.75} 0V${S}M0 0H${S}V${S}H0Z" fill="none" stroke="var(--track)" vector-effect="non-scaling-stroke"/>
      <path d="${d}" fill="none" style="stroke:${colors[channel]}" stroke-width="2.2" vector-effect="non-scaling-stroke"/>`
      + points().map((p, i) => `<ellipse cx="${p.x * S}" cy="${(1 - p.y) * S}" rx="${(i === held ? 9 : 6.5) * k}" ry="${i === held ? 9 : 6.5}" style="fill:var(--knob);stroke:${colors[channel]}" stroke-width="2.2" vector-effect="non-scaling-stroke"/>`).join('');
  };
  const spot = e => {
    const r = svg.getBoundingClientRect(), k = S + M * 2;
    return { x: ((e.clientX - r.left) / r.width * k - M) / S, y: 1 - ((e.clientY - r.top) / r.height * k - M) / S, r };
  };
  const clamp = v => Math.min(Math.max(v, 0), 1);
  svg.addEventListener('pointerdown', e => {
    const p = spot(e), near = points().map((q, i) => [Math.hypot((q.x - p.x) * p.r.width, (q.y - p.y) * p.r.height), i]).sort((a, b) => a[0] - b[0])[0];
    svg.setPointerCapture(e.pointerId);
    if (near[0] < 26) {
      held = near[1];
      if (tapped.i === held && e.timeStamp - tapped.time < 350) { // double-tap removes a point
        const i = held, end = i === 0 || i === points().length - 1; held = null; tapped = { time: 0, i: -1 };
        edit(() => { if (end) points()[i] = i ? { x: 1, y: 1 } : { x: 0, y: 0 }; else points().splice(i, 1); }, false); commit();
      } else tapped = { time: e.timeStamp, i: held };
    } else if (points().length < 12) {
      const n = { x: clamp(p.x), y: clamp(p.y) };
      edit(() => { points().push(n); points().sort((a, b) => a.x - b.x); }); held = points().indexOf(n);
    }
    paintCurve();
  });
  svg.addEventListener('pointermove', e => {
    if (held === null) return;
    const p = spot(e), list = points(), lo = held ? list[held - 1].x + 0.01 : 0, hi = held < list.length - 1 ? list[held + 1].x - 0.01 : 1;
    if (Math.hypot(p.x - list[held].x, p.y - list[held].y) < 0.01) return;
    tapped.i = -1;
    edit(() => { list[held] = { x: Math.min(Math.max(p.x, lo), hi), y: clamp(p.y) }; }); paintCurve();
  });
  const end = () => { held = null; commit(); paintCurve(); };
  svg.addEventListener('pointerup', end); svg.addEventListener('pointercancel', end);
  requestAnimationFrame(paintCurve);
  return [el('div', { class: 'curves' }, el('div', { style: 'position: relative' }, svg), el('div', {},
    choices([['All', 'rgb'], ['Red', 'red'], ['Green', 'green'], ['Blue', 'blue']], channel, v => { channel = v; paintCurve(); }, 'Channel'), resetButton('curves')))];
}

// Crop

const RATIOS = { Free: null, Original: 'original', Square: 1, '4:5': 4 / 5, '5:7': 5 / 7, '3:2': 3 / 2, '4:3': 4 / 3, '16:9': 16 / 9 };
let tall = false;
function ratio() {
  const v = RATIOS[ratioName]; if (!v) return null;
  const [w, h] = engine.outputSize(settings, false);
  let r = v === 'original' ? w / h : v;
  if (v !== 'original' && v !== 1) r = tall ? Math.min(r, 1 / r) : Math.max(r, 1 / r);
  return r * h / w;
}
function cropPanel() {
  const setRatio = name => {
    const [w, h] = engine.outputSize(settings, false);
    if (name === ratioName && typeof RATIOS[name] === 'number' && name !== 'Square') tall = !tall; else tall = h > w || (name === '4:5' || name === '5:7');
    ratioName = name; const r = ratio();
    change(s => { if (r) s.crop = fitCrop(s.crop, r); });
  };
  const turn = (name, label, work) => el('button', { class: 'icon', 'aria-label': label, onclick: () => { work(); } }, icon(name));
  return [
    el('div', { class: 'row scroll', role: 'group', 'aria-label': 'Shape' }, Object.keys(RATIOS).map(n => {
      const flipped = n === ratioName && tall !== (typeof RATIOS[n] === 'number' && RATIOS[n] < 1);
      return el('button', { class: 'chip', 'aria-pressed': String(n === ratioName), onclick: () => setRatio(n) }, typeof RATIOS[n] === 'number' && RATIOS[n] !== 1 && flipped ? n.split(':').reverse().join(':') : n);
    })),
    adjust('Straighten', 'straighten', { min: -45, max: 45, step: 0.1, show: v => `${signed(v)}°` }),
    el('div', { class: 'row' },
      turn('rotateLeft', 'Rotate left', () => change(s => { rotate(s, false); ratioName = 'Free'; })), turn('rotateRight', 'Rotate right', () => change(s => { rotate(s, true); ratioName = 'Free'; })),
      turn('flip', 'Flip', () => change(flip)), el('span', { class: 'grow' }), resetButton('crop')),
  ];
}
const cropBox = $('crop');
for (const [x, y] of [[-1, -1], [0, -1], [1, -1], [1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0]]) {
  const h = el('i', { 'data-x': x, 'data-y': y }); h.style.left = (x + 1) * 50 + '%'; h.style.top = (y + 1) * 50 + '%'; cropBox.append(h);
}
function drawCropBox() {
  if (cropBox.hidden) return;
  const c = settings.crop;
  Object.assign(cropBox.style, { left: c.x * 100 + '%', top: c.y * 100 + '%', width: c.width * 100 + '%', height: c.height * 100 + '%' });
}
{
  let from = null;
  cropBox.addEventListener('pointerdown', e => {
    e.stopPropagation(); cropBox.setPointerCapture(e.pointerId);
    from = { x: e.clientX, y: e.clientY, crop: { ...settings.crop }, hx: Number(e.target.dataset.x || 0), hy: Number(e.target.dataset.y || 0), id: e.pointerId };
  });
  cropBox.addEventListener('pointermove', e => {
    if (!from || e.pointerId !== from.id) return;
    settings.crop = dragCrop(from.crop, from.hx, from.hy, (e.clientX - from.x) / view.w, (e.clientY - from.y) / view.h, ratio());
    drawCropBox();
  });
  const end = () => { if (from) { from = null; commit(); markTabs(); } };
  cropBox.addEventListener('pointerup', end); cropBox.addEventListener('pointercancel', end);
}

// Presets and copying

function applyLook(l) { change(s => Object.assign(s, copy(l))); }
function presetsPanel() {
  const list = el('div');
  store.all('presets').then(items => list.replaceChildren(...items.map(p => el('div', { class: 'item' },
    el('button', { onclick: () => { applyLook(p.look); note(`${p.name} applied`); } }, el('span', {}, p.name)),
    el('button', { class: 'icon', 'aria-label': `Delete ${p.name}`, onclick: async () => { await store.remove('presets', p.id); build(); } }, icon('trash')))),
    items.length ? '' : el('p', { class: 'small' }, 'Presets you save show up here. They keep everything except the crop and the V-Log setting.')));
  return [
    el('div', { class: 'row' },
      el('button', { class: 'chip', onclick: () => { clipboard = look(settings); keep.set('clipboard', clipboard); build(); note('Edits copied. Open another photo and tap Paste.'); } }, 'Copy edits'),
      el('button', { class: 'chip', disabled: !clipboard, onclick: () => { applyLook(clipboard); note('Edits pasted'); } }, 'Paste'),
      el('button', { class: 'chip', onclick: namePreset }, 'Save as preset')),
    list,
    el('button', { class: 'reset', onclick: () => { change(s => Object.assign(s, defaults())); note('All edits reset. Undo brings them back.'); } }, 'Reset all edits'),
  ];
}
function namePreset() {
  const name = el('input', { type: 'text', id: 'presetName', maxLength: 60, placeholder: 'Preset name', 'aria-label': 'Preset name', autocomplete: 'off' });
  const form = el('form', { class: 'sheet', onsubmit: async e => {
    e.preventDefault(); if (!name.value.trim()) return name.focus();
    const ok = await store.put('presets', { id: String(Date.now()), name: name.value.trim(), look: look(settings), time: Date.now() });
    closeSheets(); build(); if (ok) note('Preset saved'); else warnStorage();
  } }, sheetTop('Save a preset', 'Cancel'), name, el('button', { class: 'main wide' }, 'Save'));
  $('namer').replaceChildren(form); $('namer').showModal(); name.focus();
}

// Sheets

const closeSheets = () => document.querySelectorAll('dialog[open]').forEach(d => d.close());
const sheetTop = (title, close = 'Done') => el('div', { class: 'top' }, el('h2', {}, title), el('button', { type: 'button', onclick: closeSheets }, close));
document.querySelectorAll('dialog').forEach(d => d.addEventListener('click', e => { if (e.target === d) d.close(); }));

$('photosButton').onclick = async () => {
  if (busy) return;
  if (photo) await saveNow();
  const items = await store.all('photos');
  if (!items.length) return choose();
  const paintList = list => $('photos').replaceChildren(el('div', { class: 'sheet' }, sheetTop('Photos'),
    list.map(r => el('div', { class: 'item' + (r === record || r.id === record?.id ? ' on' : '') },
      el('button', { onclick: () => { closeSheets(); if (r.id !== record?.id) open(r); } }, r.thumb ? el('img', { src: r.thumb, alt: '' }) : el('img', { alt: '' }),
        el('span', {}, r.name, el('small', {}, same(complete(r.settings), standard) ? 'No edits yet' : 'Edited'))),
      r.id === record?.id ? null : el('button', { class: 'icon', 'aria-label': `Remove ${r.name}`, onclick: async () => { await store.remove('photos', r.id); paintList(list.filter(i => i !== r)); } }, icon('trash')))),
    el('button', { class: 'main wide', onclick: choose }, 'Open photos'),
    el('p', { class: 'small' }, 'Removing a photo here deletes its edits in Tree House, not the photo in your phone’s library.')));
  paintList(items); $('photos').showModal();
};

// Export

const frameChoice = { ...frameDefaults, ...keep.get('frame', {}), caption: '' };
let downloads = null;
globalThis.claude?.use?.('downloads').then(d => { downloads = d; }).catch(() => {});

$('exportButton').onclick = () => {
  if (busy) return;
  engine.render(settings, { long: 1000 });
  const picture = document.createElement('canvas'); picture.width = engine.canvas.width; picture.height = engine.canvas.height;
  picture.getContext('2d').drawImage(engine.canvas, 0, 0);
  paint(false); exportOptions(picture);
  if (!$('exporter').open) $('exporter').showModal();
};
function exportOptions(picture) {
  const canvas = el('canvas'), box = el('div', { class: 'sheet' }), size = engine.outputSize(settings), raw = isRaw(record.name), full = Math.max(...size);
  const trouble = keep.get('fullFailed', false);
  let long = raw && trouble ? 3000 : 0;
  const shotOn = describe(record.details || {}), hasShot = !!(shotOn.camera || shotOn.settings);
  const show = () => {
    const l = layout([picture.width, picture.height], frameChoice, record.details), ctx = canvas.getContext('2d');
    canvas.width = l.w; canvas.height = l.h;
    ctx.fillStyle = `rgb(${PAPERS[frameChoice.paper]})`; ctx.fillRect(0, 0, l.w, l.h); ctx.drawImage(picture, l.x, l.y);
    if (l.lines.length) drawWords(ctx, l, frameChoice.paper, l.h - l.bottom);
    keep.set('frame', { ...frameChoice, caption: '' });
  };
  const fill = () => {
    const framed = frameChoice.style !== 'None', total = layout(size, frameChoice, record.details);
    const sizes = [[`Full size, ${total.w} × ${total.h}`, 0], ...[3000, 2048, 1080].filter(v => v < full).map(v => [`${v} pixels on the long side`, v])];
    box.replaceChildren(...[sheetTop('Export photo', 'Cancel'), el('div', { class: 'preview' }, canvas),
      el('h3', {}, 'Frame'), choices([['None', 'None'], ['Border', 'Border'], ['Polaroid', 'Polaroid']], frameChoice.style, v => { frameChoice.style = v; fill(); }, 'Frame'),
      framed && el('h3', {}, 'Frame color'), framed && choices(Object.keys(PAPERS).map(k => [k, k]), frameChoice.paper, v => { frameChoice.paper = v; show(); }, 'Frame color'),
      framed && slider({ name: 'Frame width', min: 1, max: 20, neutral: 6, step: 0.5, get: () => frameChoice.width, set: v => { frameChoice.width = v; show(); }, commit: fill }),
      frameChoice.style === 'Polaroid' && el('input', { type: 'text', id: 'caption', placeholder: 'Caption', 'aria-label': 'Caption', maxLength: 80, value: frameChoice.caption, oninput: e => { frameChoice.caption = e.target.value; show(); } }),
      framed && hasShot && el('label', { class: 'check' }, el('input', { type: 'checkbox', checked: frameChoice.camera, onchange: e => { frameChoice.camera = e.target.checked; fill(); } }), el('span', {}, 'Camera settings', el('small', {}, [shotOn.camera, shotOn.settings].filter(Boolean).join('  ·  ')))),
      el('h3', {}, 'Size'), el('select', { 'aria-label': 'Size', onchange: e => { long = Number(e.target.value); } }, sizes.map(([n, v]) => el('option', { value: v, selected: v === long }, n))),
      photo.more && el('p', { class: 'small' }, trouble ? 'Full size ran out of memory last time, so a smaller size is selected.' : 'Full size develops the whole RAW again, which takes longer and needs a recent phone. Your edits are saved first.'),
      el('button', { class: 'main wide', onclick: () => run(long) }, 'Create photo')].filter(Boolean));
    show();
  };
  const run = async longEdge => {
    const bar = el('progress', { max: 1, value: 0, 'aria-label': 'Progress' }), text = el('p', {}, 'Creating your photo…');
    box.replaceChildren(sheetTop('Export photo', ''), el('div', { class: 'preview' }, canvas), text, bar);
    await saveNow(); busy = true;
    $('exporter').oncancel = e => e.preventDefault();
    const again = !!photo.more && (!longEdge || longEdge > 3000);
    let whole = null;
    try {
      if (again) {
        text.textContent = 'Developing the full RAW…'; keep.set('fullFailed', true);
        engine.unload(); engine.drop('a', 'b');
        whole = await openPhoto(record.file, record.name, { full: true }); engine.upload(whole); whole.half = null;
        text.textContent = 'Creating your photo…';
      }
      const done = await saveJPEG(engine, settings, { frame: frameChoice, details: record.details, long: longEdge, onProgress: v => { bar.value = v; } });
      if (again) keep.set('fullFailed', false);
      finished(done);
    } catch (e) {
      box.replaceChildren(sheetTop('Export photo', 'Close'), el('p', {}, `${e.message} Your edits are safe. Try a smaller size.`), el('button', { class: 'main wide', onclick: fill }, 'Back'));
    } finally {
      if (again) engine.upload(photo);
      busy = false; $('exporter').oncancel = null; draw();
    }
  };
  const finished = ({ blob, width, height }) => {
    const name = record.name.replace(/\.[^.]+$/, '') + '-treehouse.jpg', url = URL.createObjectURL(blob), file = new File([blob], name, { type: 'image/jpeg' });
    $('exporter').addEventListener('close', () => URL.revokeObjectURL(url), { once: true });
    const status = el('p', { class: 'small', role: 'status' });
    const save = async () => {
      try {
        if (downloads) await downloads.save({ filename: name, data: blob });
        else if (navigator.canShare?.({ files: [file] })) await navigator.share({ files: [file] });
        else { const a = el('a', { href: url, download: name }); document.body.append(a); a.click(); a.remove(); }
      } catch (e) { if (e.name !== 'AbortError') status.textContent = 'That didn’t save. Touch and hold the photo instead, then choose Save to Photos.'; }
    };
    box.replaceChildren(sheetTop('Your photo is ready'), el('div', { class: 'preview' }, el('img', { src: url, alt: 'Finished photo' })),
      el('p', {}, 'Touch and hold the photo, then choose Save to Photos. Or use the button.'),
      el('p', { class: 'small' }, `${width} × ${height} JPEG, ${(blob.size / 1e6).toFixed(1)} MB`), status, el('button', { class: 'main wide', onclick: save }, downloads ? 'Save file' : 'Save or share'));
  };
  $('exporter').replaceChildren(box); fill();
}

// Gestures on the photo

{
  const stage = $('stage'), fingers = new Map(); let start = null, hold = 0, tapped = 0;
  const before = on => { if (showBefore === on) return; showBefore = on; $('detail').hidden = true; if (on) note('Before', true); else note(''); draw(); };
  const local = e => { const r = stage.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };
  const middle = () => { const p = [...fingers.values()], n = p.length; return { x: p.reduce((a, v) => a + v.x, 0) / n, y: p.reduce((a, v) => a + v.y, 0) / n, d: n > 1 ? Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y) : 0 }; };
  stage.addEventListener('pointerdown', e => {
    if (!photo || busy || e.target.closest('button, #histogram, #welcome')) return;
    stage.setPointerCapture(e.pointerId); fingers.set(e.pointerId, local(e));
    start = { ...middle(), moved: false, many: fingers.size > 1 || start?.many };
    clearTimeout(hold);
    if (fingers.size === 1 && !picking && !cropping()) hold = setTimeout(() => { start.moved = true; before(true); }, 280);
  });
  stage.addEventListener('pointermove', e => {
    if (!fingers.has(e.pointerId)) return;
    fingers.set(e.pointerId, local(e));
    const m = middle();
    if (!start.moved && Math.hypot(m.x - start.x, m.y - start.y) < 7 && Math.abs(m.d - start.d) < 7) return;
    start.moved = true; clearTimeout(hold);
    if (cropping() || showBefore) return;
    view.x += m.x - start.x; view.y += m.y - start.y;
    if (m.d && start.d) zoom(view.scale * m.d / start.d, m.x, m.y);
    Object.assign(start, m); place(); clearTimeout(settle); settle = setTimeout(sharpen, 180);
  });
  const up = e => {
    if (!fingers.delete(e.pointerId)) return;
    clearTimeout(hold); before(false);
    if (fingers.size) { Object.assign(start, middle()); return; }
    const p = local(e), { moved, many } = start; start = null;
    if (moved || many || e.type !== 'pointerup') return;
    const x = (p.x - view.x) / view.scale / view.w, y = (p.y - view.y) / view.scale / view.h;
    if (picking) {
      if (x < 0 || y < 0 || x > 1 || y > 1) return;
      const wb = engine.pick(settings, true, x, y); picking = false;
      if (wb) { note(''); change(s => { s.whiteBalance = wb; }); } else { note('That spot is too dark. Try a brighter one.'); build(); }
    } else if (!cropping() && e.timeStamp - tapped < 330) {
      tapped = 0; if (view.scale > 1.05) view.scale = 1; else zoom(3, p.x, p.y);
      place(); draw();
    } else tapped = e.timeStamp;
  };
  stage.addEventListener('pointerup', up); stage.addEventListener('pointercancel', up);
  stage.addEventListener('wheel', e => { if (!photo || cropping()) return; e.preventDefault(); const p = local(e); zoom(view.scale * Math.exp(-e.deltaY / 300), p.x, p.y); place(); clearTimeout(settle); settle = setTimeout(sharpen, 180); }, { passive: false });
  const b = $('before');
  b.addEventListener('pointerdown', e => { b.setPointerCapture(e.pointerId); before(true); });
  for (const t of ['pointerup', 'pointercancel']) b.addEventListener(t, () => before(false));
  b.addEventListener('keydown', e => { if (e.key === ' ' || e.key === 'Enter') before(true); }); b.addEventListener('keyup', () => before(false));
}
for (const t of ['gesturestart', 'contextmenu']) document.addEventListener(t, e => { if (!e.target.closest?.('.preview, input')) e.preventDefault(); });
$('histogram').onclick = () => { histogramMode = histogramMode === 'color' ? 'brightness' : 'color'; keep.set('histogram', histogramMode); drawHistogram(); };
$('undo').append(icon('undo')); $('redo').append(icon('redo')); $('before').append(icon('before'));
$('undo').onclick = () => step(past, future); $('redo').onclick = () => step(future, past);
addEventListener('keydown', e => { if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z' && !e.target.closest('input')) { e.preventDefault(); e.shiftKey ? step(future, past) : step(past, future); } });
new ResizeObserver(() => { if (photo && !busy) { place(); draw(); } }).observe($('stage'));

// Start

function startEngine() {
  engine = new Engine($('canvas'));
}
$('canvas').addEventListener('webglcontextlost', e => { e.preventDefault(); busy = true; });
$('canvas').addEventListener('webglcontextrestored', async () => { startEngine(); busy = false; if (photo) { engine.upload(photo); draw(); } });
try {
  startEngine();
  store.all('photos').then(items => {
    const last = items.find(r => r.id === keep.get('last')); if (last && !photo) open(last);
  });
  try { navigator.storage?.persist?.().catch(() => {}); } catch { /* not offered */ }
  if (!globalThis.claude && 'serviceWorker' in navigator && location.protocol === 'https:') navigator.serviceWorker.register('sw.js').catch(() => {});
} catch (e) {
  $('welcome').replaceChildren(el('h1', {}, 'Tree House can’t start'), el('p', {}, e.message));
}
