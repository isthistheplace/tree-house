// A drawn landscape to practise on, for people without a photo to hand.
export async function samplePhoto() {
  const c = document.createElement('canvas'), w = c.width = 2400, h = c.height = 1600, g = c.getContext('2d');
  let seed = 7; const random = () => (seed = seed * 16807 % 2147483647) / 2147483647;
  const fade = (x0, y0, x1, y1, stops) => { const f = g.createLinearGradient(x0, y0, x1, y1); stops.forEach(([a, b]) => f.addColorStop(a, b)); return f; };
  g.fillStyle = fade(0, 0, 0, 1000, [[0, '#5e86ab'], [0.45, '#a9bfcb'], [0.8, '#efd3ac'], [1, '#f4c48f']]); g.fillRect(0, 0, w, h);
  const sun = g.createRadialGradient(1660, 760, 0, 1660, 760, 760);
  sun.addColorStop(0, 'rgba(255,244,214,.95)'); sun.addColorStop(0.09, 'rgba(255,236,190,.75)'); sun.addColorStop(1, 'rgba(255,220,160,0)');
  g.fillStyle = sun; g.fillRect(0, 0, w, h);
  const hill = (base, size, top, bottom, k) => {
    g.beginPath(); g.moveTo(0, h);
    for (let x = 0; x <= w; x += 8) g.lineTo(x, base - size * (Math.sin(x / 520 + k) + 0.45 * Math.sin(x / 210 + k * 2.3) + 0.12 * Math.sin(x / 61 + k * 5)));
    g.lineTo(w, h); g.closePath(); g.fillStyle = fade(0, base - size * 1.5, 0, Math.min(base + 420, h), [[0, top], [1, bottom]]); g.fill();
  };
  hill(860, 70, '#8fa3ad', '#b9b9aa', 0.4); hill(960, 80, '#6f8b86', '#93a284', 2.1); hill(1080, 74, '#4f7560', '#74905c', 3.7);
  hill(1230, 60, '#5f8a48', '#35602f', 5.2);
  for (let i = 0; i < 5200; i++) {
    const y = 1290 + random() ** 1.4 * 310, x = random() * w, s = (y - 1200) / 26;
    g.strokeStyle = `hsla(${78 + random() * 45},${35 + random() * 25}%,${22 + random() * 30}%,.55)`; g.lineWidth = 1 + s / 8;
    g.beginPath(); g.moveTo(x, y); g.lineTo(x + (random() - 0.5) * s, y - s * (1 + random())); g.stroke();
  }
  g.strokeStyle = '#4a3a2c'; g.lineCap = 'round';
  const branch = (x, y, a, len, t) => {
    if (t < 3) return;
    const x2 = x + Math.cos(a) * len, y2 = y + Math.sin(a) * len;
    g.lineWidth = t; g.beginPath(); g.moveTo(x, y); g.lineTo(x2, y2); g.stroke();
    branch(x2, y2, a - 0.25 - random() * 0.35, len * 0.78, t * 0.66); branch(x2, y2, a + 0.2 + random() * 0.4, len * 0.76, t * 0.62);
  };
  branch(700, 1330, -Math.PI / 2, 210, 52);
  for (let i = 0; i < 2600; i++) {
    const a = random() * 6.283, r = Math.sqrt(random()), x = 700 + Math.cos(a) * r * 330, y = 800 + Math.sin(a) * r * 260;
    const light = 24 + 24 * ((x - 370) / 660) + 14 * ((1060 - y) / 520) + random() * 12;
    g.fillStyle = `hsla(${88 + random() * 34},${34 + random() * 18}%,${light}%,.8)`;
    g.beginPath(); g.ellipse(x, y, 10 + random() * 20, 7 + random() * 13, random() * 3, 0, 6.283); g.fill();
  }
  const blob = await new Promise(r => c.toBlob(r, 'image/jpeg', 0.95));
  c.width = c.height = 0;
  return new File([blob], 'Sample hills.jpg', { type: 'image/jpeg' });
}
