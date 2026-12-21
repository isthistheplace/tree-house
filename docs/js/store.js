// Keeps photos in progress and presets on this phone, in the browser's own database.
let opening;
const memory = { photos: new Map(), presets: new Map() };
export let lasting = true; // false when the browser refuses to keep anything

function open() {
  return opening ||= new Promise((resolve, reject) => {
    const r = indexedDB.open('tree-house', 1);
    r.onupgradeneeded = () => { r.result.createObjectStore('photos', { keyPath: 'id' }); r.result.createObjectStore('presets', { keyPath: 'id' }); };
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
}
async function ask(kind, mode, work) {
  const db = await open();
  return new Promise((resolve, reject) => {
    const t = db.transaction(kind, mode), r = work(t.objectStore(kind));
    t.oncomplete = () => resolve(r?.result);
    t.onerror = t.onabort = () => reject(t.error || new Error('Storage is full'));
  });
}
export async function put(kind, item) {
  memory[kind].set(item.id, item);
  try { await ask(kind, 'readwrite', s => s.put(item)); return true; } catch { lasting = false; return false; }
}
export async function get(kind, id) {
  if (memory[kind].has(id)) return memory[kind].get(id);
  try { return await ask(kind, 'readonly', s => s.get(id)); } catch { return undefined; }
}
export async function remove(kind, id) {
  memory[kind].delete(id);
  try { await ask(kind, 'readwrite', s => s.delete(id)); } catch { /* only in memory */ }
}
export async function all(kind) {
  let items = [];
  try { items = await ask(kind, 'readonly', s => s.getAll()); } catch { lasting = false; }
  const byId = new Map(items.map(i => [i.id, i]));
  for (const [id, i] of memory[kind]) byId.set(id, i);
  return [...byId.values()].sort((a, b) => b.time - a.time);
}
