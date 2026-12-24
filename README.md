# Tree House

A photo editor for the Mac and iPhone. It never changes the original files.

## Run it on a Mac

The app is built from source. This builds `Tree House.app` in this folder and opens it:

    ./build.sh --run

This needs only Apple's Command Line Tools. There is nothing else to install.

## Run it on an iPhone

This needs a Mac with Xcode 16 or newer, and an iPhone with iOS 17 or newer.

1. Open `Tree House.xcodeproj`. In Xcode › Settings › Accounts, add your Apple ID; a free one works.
2. Select the Tree House project, then the Tree House target › Signing & Capabilities, and choose your Team. If Xcode says the bundle identifier is taken, change it to one of your own.
3. Connect the iPhone, choose it at the top of the window and press ⌘R. The first time, the iPhone asks you to turn on Developer Mode (Settings › Privacy & Security), and to trust your Apple ID (Settings › General › VPN & Device Management).

With a free Apple ID the app stops opening after 7 days; press ⌘R again to renew it. Photos and edits stay.

On iPhone, drag anywhere on a slider's row to move it, tap its number to type, and double-tap to reset it. Use two fingers to zoom and move the photo. Tree House works on its own copies of photos, which the Files app shows under On My iPhone › Tree House.

## What it does

- Opens RAW (including Lumix S5II `.RW2`, through macOS), JPEG, HEIC, PNG and TIFF
- Exposure, contrast, highlights, shadows, whites, blacks
- Tone curves for RGB, red, green and blue
- White balance, with a picker for neutral areas
- Vibrance, saturation, and a color mixer for eight color ranges
- Color wheels for shadows, midtones and highlights
- Masks: subject (found on your Mac), brush, linear, radial, brightness range and color range, each with its own adjustments
- Blurs: radial, tilt-shift, background, motion, spin, zoom and whole photo
- Clarity, vignette, grain, sharpening, noise reduction
- Crop to preset or custom proportions, or drag four corners separately; straighten, rotate, flip
- Distortion (tilt, stretch, pinch or bulge, swirl) and crop shapes such as oval and arch
- Grids, rulers and guide lines over the photo, which never appear in exports
- Smooth zoom with a slider, pinch, or ⌘-scroll
- Brightness and color histograms, before/after, undo and redo
- Keeps a list of photos in progress, saves edits as you work, and reopens the last photo
- Copy and paste edits between photos, and save them as presets
- Export to JPEG, 10-bit HEIC, 16-bit PNG or 16-bit TIFF, with an optional border or polaroid-style frame
- Add a watermark, the camera settings used for the shot, or both to an export, with or without a frame, in any font on the Mac
- Light and dark looks that follow the Mac's appearance setting

## Shortcuts

| Action | Keys |
| --- | --- |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Copy / Paste edits | ⌘C / ⌘V |
| Choose which edits to copy | ⌥⌘C |
| Open / Export | ⌘O / ⌘E |
| Save progress now | ⌘S |
| Save as preset | ⇧⌘P |
| Stop using the current tool | Esc |
| Edit, Crop, Masks, Blur | E, C, M, B |
| Duplicate / delete a mask or blur | ⌘D / ⌫ |
| Show the mask in red | O |
| Brush size | [ and ] |
| Move around while painting | Hold Space |
| Zoom in / out | ⌘+ / ⌘− |
| Fit / actual size | ⌘0 / ⌘1 |
| Zoom at the pointer | ⌘-scroll or pinch |
| Zoom to a spot | Double-click the photo |
| Grid / Rulers | G / R |
| Rotate | ⌘[ and ⌘] |
| Before / after | \ |
| Show or hide the photo list | ⌃⌘S |
| Reset one setting | Double-click it |
| Reset all edits | ⇧⌘R |

In a text field, ⌘Z, ⌘X, ⌘C, ⌘V and ⌘A work on the text as usual.

## Where things are saved

- Edits: a small file beside each photo, such as `P1000123.RW2.treehouse.json`. Keep it with the photo if you move it. If the folder is read-only, edits go to `~/Library/Application Support/Tree House/Edits`.
- List of photos, with a second copy of their edits: `~/Library/Application Support/Tree House/Photos.json`
- Presets: `~/Library/Application Support/Tree House/Presets`

## Smooth color

Edits run in 16-bit floating point. Rounding to 8 bits happens once, at the very end, with dithering, so gradients do not turn into bands. The preview renders straight into the screen's own color space to avoid a second rounding. JPEG compression below quality 100 removes the dithering, so 100 is the default.

## How the code is laid out

- `Sources/PhotoCore`: the image engine, with no interface code. Core Image runs it on the GPU.
  - `PhotoSource` decodes files. `Pipeline` applies edits in a fixed order. `GeometryMap` says where each spot of the finished picture comes from, for both drawing and handles. `Kernels` holds the GPU code.
- `Sources/Shared`: the state of the photo being edited, and the controls and overlays both apps use (SwiftUI)
- `Sources/TreeHouse`: the Mac app's window
- `Sources/TreeHousePhone`: the iPhone app's screens and touch handling. `Tree House.xcodeproj` builds it, and picks up new files in these folders by itself.
- `Sources/CoreCheck`: engine tests. Run `./check.sh`, or `./check.sh photo.RW2` to test a real file too.
- `TREEHOUSE_DATA=/tmp/data "Tree House.app/Contents/MacOS/TreeHouse" --ui-check a.jpg b.jpg folder` clicks through the real window and saves pictures of it. Use copies of photos, because it edits them.

Video or V-Log support would be a new decoder next to `PhotoSource`, feeding the same pipeline, plus a V-Log to linear conversion step.
