// Small building blocks for the panels.
export function el(tag, props = {}, ...children) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'class') e.className = v;
    else if (k in e && k !== 'style') e[k] = v;
    else if (v !== false && v != null) e.setAttribute(k, v);
  }
  e.append(...children.flat().filter(c => c != null && c !== false));
  return e;
}
const paths = {
  undo: 'M8 5 4 9l4 4M4 9h9a5 5 0 0 1 0 10h-3', redo: 'M14 5l4 4-4 4M18 9H9a5 5 0 0 0 0 10h3',
  before: 'M11 4v14M11 6H5a1 1 0 0 0-1 1v8a1 1 0 0 0 1 1h6M14 6h3a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1h-3',
  light: 'M11 7a4 4 0 1 0 0 8 4 4 0 0 0 0-8M11 2v1.5M11 18.5V20M2 11h1.5M18.5 11H20M4.6 4.6l1 1M16.4 16.4l1 1M4.6 17.4l1-1M16.4 5.6l1-1',
  color: 'M11 3s6 6 6 10a6 6 0 0 1-12 0c0-4 6-10 6-10zM8 13a3 3 0 0 0 3 3',
  curves: 'M4 4v14h14M4 18C10 17 9 7 18 5', wheels: 'M11 3a8 8 0 1 0 0 16 8 8 0 0 0 0-16M11 3v16M4 7l14 8M18 7 4 15',
  mixer: 'M8 4a4 4 0 1 0 0 8 4 4 0 0 0 0-8M14 4a4 4 0 1 0 0 8 4 4 0 0 0 0-8M11 10a4 4 0 1 0 0 8 4 4 0 0 0 0-8',
  effects: 'M11 3l1.8 5.2L18 10l-5.2 1.8L11 17l-1.8-5.2L4 10l5.2-1.8zM17 15v4M15 17h4',
  detail: 'M11 4 3 18h16zM11 4v14', crop: 'M6 2v14h14M2 6h14v14', presets: 'M4 6h14M4 11h14M4 16h14M8 4v4M14 9v4M9 14v4',
  rotateLeft: 'M4 5v5h5M5 10a7 7 0 1 1 0 4', rotateRight: 'M18 5v5h-5M17 10a7 7 0 1 0 0 4', flip: 'M11 3v16M8 6 3 16h5zM14 6l5 10h-5z',
  trash: 'M4 6h14M9 6V4h4v2M6 6l1 12h8l1-12', pick: 'M13 5l4 4M11 7l4 4-7 7H4v-4zM14 4a2 2 0 0 1 4 4l-2 2-4-4z',
};
export function icon(name) {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  s.setAttribute('viewBox', '0 0 22 22'); s.setAttribute('aria-hidden', 'true'); p.setAttribute('d', paths[name]); s.append(p);
  return s;
}

/**
 * A slider that moves by how far the finger moves, so touching it by accident while scrolling
 * changes nothing. Double-tap puts it back.
 */
export function slider({ name, get, set, commit, min = -100, max = 100, neutral = 0, step = 1, show = v => v, tint }) {
  const out = el('output'), root = el('div', { class: 'slider' + (tint ? ' tinted' : ''), role: 'slider', tabIndex: 0, 'aria-label': name, 'aria-valuemin': min, 'aria-valuemax': max },
    el('div', {}, el('span', {}, name), out), el('i', {}, el('b')));
  if (tint) root.style.setProperty('--tint', `linear-gradient(90deg, ${tint})`);
  const at = v => (v - min) / (max - min) * 100;
  const draw = () => {
    const v = get(), a = at(v), n = at(neutral);
    root.style.setProperty('--at', a + '%'); root.style.setProperty('--from', Math.min(a, n) + '%'); root.style.setProperty('--span', Math.abs(a - n) + '%');
    out.textContent = show(v); root.classList.toggle('changed', v !== neutral);
    root.setAttribute('aria-valuenow', v); root.setAttribute('aria-valuetext', show(v));
  };
  const change = v => {
    v = Math.min(Math.max(Math.round(v / step) * step, min), max);
    v = Number(v.toFixed(3));
    if (v !== get()) { set(v); draw(); }
  };
  let from = null, tapped = 0;
  root.addEventListener('pointerdown', e => { from = { x: e.clientX, v: get(), moved: false, id: e.pointerId }; });
  root.addEventListener('pointermove', e => {
    if (!from || e.pointerId !== from.id) return;
    const dx = e.clientX - from.x;
    if (!from.moved) {
      if (Math.abs(dx) < 6) return;
      from.moved = true; from.x = e.clientX; root.setPointerCapture(e.pointerId); root.classList.add('held'); return;
    }
    change(from.v + dx / root.querySelector('i').clientWidth * (max - min));
  });
  const end = e => {
    if (!from) return;
    const { moved, v } = from; from = null; root.classList.remove('held');
    if (moved) { if (get() !== v) commit(); return; }
    if (e.type !== 'pointerup') return;
    if (e.timeStamp - tapped < 350) { tapped = 0; if (get() !== neutral) { change(neutral); commit(); } } else tapped = e.timeStamp;
  };
  root.addEventListener('pointerup', end); root.addEventListener('pointercancel', end);
  root.addEventListener('keydown', e => {
    const d = { ArrowRight: 1, ArrowUp: 1, ArrowLeft: -1, ArrowDown: -1, PageUp: 10, PageDown: -10 }[e.key];
    if (d) change(get() + d * step); else if (e.key === 'Home') change(min); else if (e.key === 'End') change(max); else if (e.key === 'Backspace' || e.key === 'Delete') change(neutral); else return;
    e.preventDefault(); commit();
  });
  draw(); root.redraw = draw;
  return root;
}

export function choices(options, value, pick, label) {
  const box = el('div', { class: 'choices', role: 'group', 'aria-label': label });
  for (const [name, v] of options) box.append(el('button', { type: 'button', 'aria-pressed': String(v === value), onclick: () => {
    for (const b of box.children) b.setAttribute('aria-pressed', String(b.dataset.name === name)); pick(v);
  }, 'data-name': name }, name));
  return box;
}

/** Direction is the color, distance from the middle is the strength. */
export function colorWheel({ name, wheel, set, commit }) {
  const dot = el('b'), root = el('div', { class: 'wheel', role: 'slider', tabIndex: 0, 'aria-label': `${name} color` }, dot);
  const draw = () => {
    const w = wheel(), a = w.hue * Math.PI / 180, d = 45 * w.amount / 100;
    dot.style.left = 50 + Math.cos(a) * d + '%'; dot.style.top = 50 + Math.sin(a) * d + '%';
    dot.style.setProperty('--c', w.amount ? `hsl(${w.hue} ${Math.round(w.amount * 0.75)}% 55%)` : 'var(--track)');
    root.setAttribute('aria-valuenow', w.amount); root.setAttribute('aria-valuetext', w.amount ? `Hue ${w.hue}, strength ${w.amount}` : 'None');
  };
  let from = null, tapped = 0;
  root.addEventListener('pointerdown', e => {
    const w = wheel(), a = w.hue * Math.PI / 180, r = root.clientWidth * 0.45;
    root.setPointerCapture(e.pointerId);
    from = { x: e.clientX, y: e.clientY, r, px: Math.cos(a) * r * w.amount / 100, py: Math.sin(a) * r * w.amount / 100, moved: false };
  });
  root.addEventListener('pointermove', e => {
    if (!from) return;
    const dx = e.clientX - from.x, dy = e.clientY - from.y;
    if (!from.moved && Math.hypot(dx, dy) < 4) return;
    from.moved = true;
    const x = from.px + dx, y = from.py + dy;
    set({ hue: Math.round((Math.atan2(y, x) * 180 / Math.PI + 360) % 360), amount: Math.round(Math.min(Math.hypot(x, y) / from.r * 100, 100)) }); draw();
  });
  const end = e => {
    if (!from) return;
    const moved = from.moved; from = null;
    if (moved) return commit();
    if (e.type === 'pointerup') { if (e.timeStamp - tapped < 350) { tapped = 0; set({ hue: 0, amount: 0 }); draw(); commit(); } else tapped = e.timeStamp; }
  };
  root.addEventListener('pointerup', end); root.addEventListener('pointercancel', end);
  root.addEventListener('keydown', e => {
    const w = wheel(), d = { ArrowRight: [5, 0], ArrowLeft: [-5, 0], ArrowUp: [0, 5], ArrowDown: [0, -5] }[e.key];
    if (!d) return;
    e.preventDefault(); set({ hue: (w.hue + d[0] + 360) % 360, amount: Math.min(Math.max(w.amount + d[1], 0), 100) }); draw(); commit();
  });
  draw(); root.redraw = draw;
  return root;
}
