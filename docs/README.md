# Tree House for phones

The phone version of Tree House. It is a web page that works like an app: no build step, nothing to install.

- Edits use the same math as the Mac app (`Kernels.swift`, ported in `js/shaders.js`), and settings have the same names and ranges.
- Opens JPEG, HEIC (where the browser does), PNG and RAW, including Lumix S5II `.RW2`, through LibRaw.
- Photos and edits stay in the browser's storage on the phone. Nothing is uploaded.

## Run it

    python3 -m http.server 8000

Then open http://localhost:8000. To put it online, serve this folder over https, for example with GitHub Pages. On an iPhone, open the page in Safari and choose Share, Add to Home Screen.

## Layout

- `js/engine.js` draws a photo with its edits; `js/shaders.js` is the GPU code
- `js/photo.js` opens files, `js/export.js` and `js/jpeg-worker.js` save them
- `js/settings.js` holds the edits, `js/app.js` the screens, `js/store.js` what is kept on the phone
- `sw.js` keeps the app available offline

Not here yet from the Mac app: masks, blurs, distortion, watermarks, and a choice of font.
