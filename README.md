# Safelight

A photo editor for the Mac. "Safelight" is a working name. It edits one photo at a time and never changes the original file.

## Run it

Open `Safelight.app`. After changing any code, rebuild and open it with:

    ./build.sh --run

This needs only Apple's Command Line Tools. There is nothing else to install.

## What it does

- Opens RAW (including Lumix S5II `.RW2`, through macOS), JPEG, HEIC, PNG and TIFF
- Exposure, contrast, highlights, shadows, whites, blacks
- Tone curves for RGB, red, green and blue
- White balance, with a picker for neutral areas
- Vibrance, saturation, and a color mixer for eight color ranges
- Clarity, vignette, grain, sharpening, noise reduction
- Crop, straighten, rotate, flip
- Histogram, before/after, 100% and 200% zoom, undo and redo
- Copy and paste edits between photos, and save them as presets
- Export to JPEG, HEIC, PNG or 16-bit TIFF

## Shortcuts

| Action | Keys |
| --- | --- |
| Open / Export | ⌘O / ⌘E |
| Copy / Paste edits | ⇧⌘C / ⇧⌘V |
| Choose which edits to copy | ⌥⌘C |
| Save as preset | ⇧⌘P |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Crop | ⌘K |
| Rotate | ⌘[ and ⌘] |
| Before / after | \ |
| Zoom to a spot | Double-click the photo |
| Reset one slider | Double-click its name |

## Where things are saved

- Edits: a small file beside each photo, such as `P1000123.RW2.safelight.json`. Keep it with the photo if you move it. If the folder is read-only, edits go to `~/Library/Application Support/Safelight/Edits`.
- Presets: `~/Library/Application Support/Safelight/Presets`

## How the code is laid out

- `Sources/PhotoCore`: the image engine, with no interface code. Core Image runs it on the GPU.
  - `PhotoSource` decodes files. `Pipeline` applies edits in a fixed order. `Kernels` holds the GPU code.
- `Sources/Safelight`: the window and controls (SwiftUI)
- `Sources/CoreCheck`: engine tests. Run `./check.sh`, or `./check.sh photo.RW2` to test a real file too.
- `Safelight.app/Contents/MacOS/Safelight --ui-check a.jpg b.jpg folder` clicks through the real window and saves pictures of it. Use copies of photos, because it edits them.

Video or V-Log support would be a new decoder next to `PhotoSource`, feeding the same pipeline, plus a V-Log to linear conversion step.
