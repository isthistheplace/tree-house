// Writes a JPEG a strip at a time. Phones refuse to make one canvas as big as a 24-megapixel
// photo, and this also keeps every pixel's color (4:4:4), which browsers' own JPEGs do not.

const ZIGZAG = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63];
const LUMA = [16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62, 18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99];
const CHROMA = [17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99, ...new Array(32).fill(99)];
const DC = [[0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0], [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0]];
const DC_VALUES = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const AC = [[0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d], [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77]];
const hex = s => s.match(/../g).map(v => parseInt(v, 16));
const AC_VALUES = [
  hex('01020300041105122131410613516107227114328191a1082342b1c11552d1f02433627282090a161718191a25262728292a3435363738393a434445464748494a535455565758595a636465666768696a737475767778797a838485868788898a92939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1f2f3f4f5f6f7f8f9fa'),
  hex('0001020311040521310612415107617113223281081442 91a1b1c109233352f0156272d10a162434e125f11718191a262728292a35363738393a434445464748494a535455565758595a636465666768696a737475767778797a82838485868788898a92939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae2e3e4e5e6e7e8e9eaf2f3f4f5f6f7f8f9fa'.replace(' ', '')),
];

function codes(counts, values) {
  const code = new Uint16Array(256), size = new Uint8Array(256);
  for (let i = 0, k = 0, c = 0; i < 16; i++, c <<= 1) for (let j = 0; j < counts[i]; j++, k++) { code[values[k]] = c++; size[values[k]] = i + 1; }
  return { code, size };
}
const DC_CODES = DC.map(c => codes(c, DC_VALUES)), AC_CODES = AC.map((c, i) => codes(c, AC_VALUES[i]));

const COS = new Float32Array(64);
for (let u = 0; u < 8; u++) for (let x = 0; x < 8; x++) COS[u * 8 + x] = Math.cos((2 * x + 1) * u * Math.PI / 16) * (u ? 0.5 : Math.SQRT1_2 / 2);

let width, tables, last, parts, out, used, bits, held;
const temp = new Float32Array(64), block = new Float32Array(64), coef = new Int32Array(64);

function byte(b) { if (used === out.length) flush(); out[used++] = b; }
function flush() { if (used) parts.push(new Blob([out.subarray(0, used)])); used = 0; }
function put(value, n) {
  held = (held << n) | value; bits += n;
  while (bits >= 8) { const b = (held >> (bits - 8)) & 255; byte(b); if (b === 255) byte(0); bits -= 8; }
  held &= (1 << bits) - 1;
}
const word = v => { byte(v >> 8 & 255); byte(v & 255); };

function start(o) {
  width = o.width; last = [0, 0, 0]; parts = []; out = new Uint8Array(1 << 20); used = bits = held = 0;
  const q = o.quality, k = q < 50 ? 5000 / q : 200 - q * 2;
  tables = [LUMA, CHROMA].map(t => t.map(v => Math.min(Math.max(Math.floor((v * k + 50) / 100), 1), 255)));
  word(0xffd8);
  if (o.exif) { word(0xffe1); word(o.exif.length + 8); for (const b of [0x45, 0x78, 0x69, 0x66, 0, 0]) byte(b); o.exif.forEach(byte); }
  tables.forEach((t, i) => { word(0xffdb); word(67); byte(i); for (const z of ZIGZAG) byte(t[z]); });
  word(0xffc0); word(17); byte(8); word(o.height); word(width); byte(3);
  for (let i = 0; i < 3; i++) { byte(i + 1); byte(0x11); byte(i ? 1 : 0); }
  for (let i = 0; i < 2; i++) for (const [kind, counts, values] of [[0, DC[i], DC_VALUES], [16, AC[i], AC_VALUES[i]]]) {
    word(0xffc4); word(19 + values.length); byte(kind | i); counts.forEach(byte); values.forEach(byte);
  }
  word(0xffda); word(12); byte(3); for (let i = 0; i < 3; i++) { byte(i + 1); byte(i ? 0x11 : 0); }
  byte(0); byte(63); byte(0);
}

const length = v => 32 - Math.clz32(v < 0 ? -v : v);
function encode(channel) {
  const table = tables[channel ? 1 : 0], dc = DC_CODES[channel ? 1 : 0], ac = AC_CODES[channel ? 1 : 0];
  for (let y = 0; y < 64; y += 8) for (let u = 0; u < 8; u++) {
    let s = 0; const k = u * 8;
    for (let x = 0; x < 8; x++) s += block[y + x] * COS[k + x];
    temp[y + u] = s;
  }
  for (let u = 0; u < 8; u++) for (let v = 0; v < 8; v++) {
    let s = 0; const k = v * 8;
    for (let y = 0; y < 8; y++) s += temp[y * 8 + u] * COS[k + y];
    coef[k + u] = Math.round(s / table[k + u]);
  }
  const d = coef[0] - last[channel]; last[channel] = coef[0];
  let n = length(d);
  put(dc.code[n], dc.size[n]); if (n) put(d < 0 ? d + (1 << n) - 1 : d, n);
  let run = 0;
  for (let i = 1; i < 64; i++) {
    const v = coef[ZIGZAG[i]];
    if (!v) { run++; continue; }
    while (run > 15) { put(ac.code[0xf0], ac.size[0xf0]); run -= 16; }
    n = Math.min(length(v), 10);
    put(ac.code[run << 4 | n], ac.size[run << 4 | n]); put(v < 0 ? v + (1 << n) - 1 : v, n);
    run = 0;
  }
  if (run) put(ac.code[0], ac.size[0]);
}

/** `rows` must be a multiple of 8, except in the last strip. */
function strip(data, rows) {
  for (let by = 0; by < rows; by += 8) for (let bx = 0; bx < width; bx += 8) for (let c = 0; c < 3; c++) {
    for (let y = 0, i = 0; y < 8; y++) {
      const row = Math.min(by + y, rows - 1) * width;
      for (let x = 0; x < 8; x++, i++) {
        const p = (row + Math.min(bx + x, width - 1)) * 4, r = data[p], g = data[p + 1], b = data[p + 2];
        block[i] = c === 0 ? 0.299 * r + 0.587 * g + 0.114 * b - 128 : c === 1 ? -0.168736 * r - 0.331264 * g + 0.5 * b : 0.5 * r - 0.418688 * g - 0.081312 * b;
      }
    }
    encode(c);
  }
}

self.onmessage = ({ data: m }) => {
  if (m.start) start(m.start);
  else if (m.rows) { strip(new Uint8Array(m.data), m.rows); self.postMessage({ done: m.rows }); }
  else if (m.end) { if (bits) put((1 << (8 - bits)) - 1, 8 - bits); word(0xffd9); flush(); self.postMessage({ blob: new Blob(parts, { type: 'image/jpeg' }) }); }
};
