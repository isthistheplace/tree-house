import AppKit
import PhotoCore
import SwiftUI

extension View {
    /// Lets the window check find this control on screen. Does nothing in normal use.
    @MainActor @ViewBuilder func uiCheck(_ name: String) -> some View {
        if UICheck.requested {
            background(GeometryReader { g in
                Color.clear.onChange(of: g.frame(in: .global), initial: true) {
                    MainActor.assumeIsolated { UICheck.frames[name] = g.frame(in: .global) }
                }
            })
        } else { self }
    }
}

/// Developer aid: `TREEHOUSE_DATA=folder TreeHouse --ui-check a.jpg b.jpg outputFolder` drives
/// the real window with mouse and keyboard events, saves pictures of it, and quits.
@MainActor
enum UICheck {
    nonisolated static let requested = CommandLine.arguments.contains("--ui-check")
        && ProcessInfo.processInfo.environment["TREEHOUSE_DATA"] != nil
    static var frames: [String: CGRect] = [:]
    static var exportStyle: FrameOptions.Style?
    /// A frame with everything written on it.
    static var exportFrame: FrameOptions = {
        var f = FrameOptions()
        f.paper = .cream; f.caption = "By the lake"; f.face.family = "Baskerville"
        f.watermark.isOn = true; f.watermark.text = "© Tree House"; f.details.isOn = true; f.details.camera = true
        return f
    }()

    static func run() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--ui-check"), a.count > i + 3 else { return }
        let urls = a[(i + 1)...(i + 3)].map { URL(fileURLWithPath: $0) }
        Task { await run(urls[0], urls[1], urls[2]); NSApp.terminate(nil) }
    }

    private static func run(_ first: URL, _ second: URL, _ out: URL) async {
        let m = EditorModel.shared
        m.clipboard = NSPasteboard(name: NSPasteboard.Name("treehouse-check-\(UUID().uuidString)"))
        func settle(_ s: Double = 0.7) async {
            try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
            while m.isLoading || m.isRendering || m.isExporting { try? await Task.sleep(nanoseconds: 50_000_000) }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        func report(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)") }
        await settle()
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 900 }) else { return report(false, "window found") }
        w.setFrame(NSRect(x: w.frame.minX, y: w.frame.minY, width: 1440, height: 900), display: true)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary] // keeps Stage Manager from shrinking it
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)

        func shot(_ name: String) {
            for w in NSApp.windows where w.isVisible && w.frame.width > 100 {
                guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { continue }
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                    .write(to: out.appendingPathComponent(name + (w.isSheet ? "-sheet" : "") + ".png"))
            }
        }
        func post(_ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int) {
            let height = w.contentView?.frame.height ?? w.frame.height
            if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: height - p.y), modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: clicks, pressure: t == .leftMouseUp ? 0 : 1) {
                NSApp.postEvent(e, atStart: false)
            }
        }
        func click(_ p: CGPoint, count: Int = 1) async {
            for i in 1...count {
                post(.leftMouseDown, p, i); try? await Task.sleep(nanoseconds: 40_000_000)
                post(.leftMouseUp, p, i); try? await Task.sleep(nanoseconds: 40_000_000)
            }
            await settle(0.7)
            if !w.isKeyWindow && m.sheet == nil { print("       (window lost focus)") }
        }
        func drag(_ a: CGPoint, _ b: CGPoint) async {
            post(.leftMouseDown, a, 1)
            for i in 1...10 {
                try? await Task.sleep(nanoseconds: 20_000_000)
                let t = CGFloat(i) / 10
                post(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), 1)
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
            post(.leftMouseUp, b, 1)
            await settle(0.7)
        }
        func key(_ c: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) async {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c,
                                        isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
            await settle(0.4)
        }
        func spot(_ name: String, _ x: Double = 0.5, _ y: Double = 0.5) -> CGPoint {
            guard let f = frames[name] else { report(false, "control “\(name)” is on screen"); return .zero }
            return CGPoint(x: f.minX + x * f.width, y: f.minY + y * f.height)
        }
        func canvas(_ x: Double, _ y: Double) -> CGPoint { // 0...1 on the photo to window points
            let r = m.viewport.photoRect, f = frames["canvas"] ?? .zero
            return CGPoint(x: f.minX + r.minX + x * r.width, y: f.minY + r.minY + y * r.height)
        }

        await settle(); shot("1-empty")
        m.add([first, second]); await settle(1)
        report(m.rendered != nil && m.entries.count == 2 && m.source?.url.lastPathComponent == first.lastPathComponent, "two photos added, first one open")
        shot("2-open")

        // Settings
        await drag(spot("Exposure"), spot("Exposure", 0.65))
        report(m.settings.exposure > 0.5, "exposure slider drags (\(m.settings.exposure))")
        m.undo(); await settle(0.5)
        report(m.settings.exposure == 0 && !m.canUndo, "one drag is one undo step")
        m.redo(); await settle(0.5)
        await click(spot("Exposure", 0.2), count: 2)
        report(m.settings.exposure == 0, "double-clicking a slider resets it")
        m.settings.contrast = 40; await settle()
        let c = spot("Contrast")
        await click(CGPoint(x: (frames["Contrast"]?.minX ?? 0) + 20, y: c.y - 18), count: 2)
        report(m.settings.contrast == 0, "double-clicking a name resets it")
        m.settings.contrast = 40; await settle()
        await click(CGPoint(x: (frames["Contrast"]?.maxX ?? 0) - 8, y: c.y - 18), count: 2)
        report(m.settings.contrast == 0, "double-clicking a number resets it")
        await click(spot("Contrast", 0.75))
        report(abs(m.settings.contrast - 50) < 6, "a single click moves the slider (\(m.settings.contrast))")
        m.resetAll(); await settle()

        report(m.settings == EditSettings(), "reset clears everything")

        // Zoom
        let v = m.viewport, fit = v.scale
        await key("=", 24); let z1 = v.scale
        await key("+", 24, [.command, .shift]); let z2 = v.scale
        report(z1 > fit && z2 > z1, "⌘= and ⌘+ zoom in (\(fit), \(z1), \(z2))")
        shot("3-zoom")
        func pixels(_ r: CGRect) -> Data? {
            CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .nominalResolution])?.cropping(to: r)
                .flatMap { NSBitmapImageRep(cgImage: $0).tiffRepresentation }
        }
        // Strips of empty panel: beside the sliders, the tool rail and the bottom bar.
        let strips = [CGRect(x: 1088, y: 160, width: 10, height: 680), CGRect(x: 1382, y: 300, width: 50, height: 560), CGRect(x: 420, y: 864, width: 200, height: 30)]
        v.reset(); await settle(); let solid = strips.map(pixels)
        v.glide(to: 4); await settle(1)
        report(strips.map(pixels) == solid && frames["canvas"]!.maxX <= 1086, "panels stay solid over a zoomed photo"); shot("3-zoom-in")
        v.glide(to: z2); await settle()
        await key("-", 27); report(v.scale < z2, "⌘− zooms out")
        await key("0", 29); report(v.zoom == .fit, "⌘0 fits the photo")
        await key("1", 18); report(v.scale == 1, "⌘1 shows actual size")
        await key("0", 29)
        var seen: [CGFloat] = []
        let watch = v.$zoom.sink { _ in seen.append(v.scale) }
        let corner = canvas(0.25, 0.25), under = m.toPhoto(CGPoint(x: corner.x - (frames["canvas"]?.minX ?? 0), y: corner.y - (frames["canvas"]?.minY ?? 0)))
        await click(corner, count: 2)
        let still = m.toPhoto(CGPoint(x: corner.x - (frames["canvas"]?.minX ?? 0), y: corner.y - (frames["canvas"]?.minY ?? 0)))
        report(v.scale >= 1 && hypot(still.x - under.x, still.y - under.y) < 0.04, "double-click zooms in on the spot clicked (\(under) \(still))")
        report(seen.count > 8 && zip(seen, seen.dropFirst()).allSatisfy { $1 >= $0 - 1e-6 && $1 / $0 < 1.6 }, "zooming glides in small steps (\(seen.count) steps)")
        watch.cancel()
        let old = v.center
        await drag(CGPoint(x: 700, y: 500), CGPoint(x: 600, y: 450))
        report(v.center.x > old.x && v.center.y > old.y, "dragging pans")
        await drag(spot("zoom", v.position, 0.5), spot("zoom", 0.5, 0.5))
        report(abs(v.position - 0.5) < 0.08, "zoom slider drags (\(v.position))")
        await click(spot("zoom", 0.2), count: 2); report(v.zoom == .fit, "double-clicking the zoom slider fits the photo")
        var slow = 0.0
        for i in 0...60 {
            let t = CACurrentMediaTime()
            v.position = CGFloat(i) / 60
            w.contentView?.layoutSubtreeIfNeeded(); w.displayIfNeeded()
            slow = max(slow, CACurrentMediaTime() - t)
            try? await Task.sleep(nanoseconds: 8_000_000)
        }
        report(slow < 0.034, String(format: "zooming stays fluid (slowest step %.0f ms)", slow * 1000))
        v.reset(); await settle(0.5)

        report(m.settings == EditSettings(), "zooming and panning change no settings")

        // Tools
        for p in ["panel Light", "panel White balance", "panel Color"] { await click(spot(p)) } // fold these to bring the curve into view
        await drag(spot("wheel Midtones"), spot("wheel Midtones", 0.9, 0.5))
        report(m.settings.grade.midtones.amount > 60 && min(m.settings.grade.midtones.hue, 360 - m.settings.grade.midtones.hue) < 5, "color wheel drags (\(m.settings.grade.midtones))")
        await drag(spot("wheel Shadows"), spot("wheel Shadows", 0.3, 0.2)); shot("4-wheels")
        report(m.settings.grade.shadows.amount > 30 && m.settings.grade.shadows.hue > 200, "shadow wheel drags")
        await click(spot("wheel Midtones", 0.5, 0.5), count: 2); report(m.settings.grade.midtones.amount == 0, "double-clicking a wheel clears it")
        m.settings.grade = ColorGrade(); await click(spot("panel Color wheels"))
        await drag(spot("curve", 0.5, 0.2), spot("curve", 0.4, 0.15))
        shot("4-curve")
        report(m.settings.curves.rgb.count == 3, "dragging on the curve adds a point")
        await click(spot("curve", 0.4, 0.15), count: 2)
        report(m.settings.curves.isIdentity, "double-clicking a curve point removes it")
        report(m.settings == EditSettings(), "folding panels changes no settings (exposure \(m.settings.exposure), contrast \(m.settings.contrast))")
        func esc() async { await key("\u{1b}", 53, []) }
        await click(spot("tool Crop"))
        report(m.tool == .crop && m.aspect == .original && m.cropAspect != nil, "Crop starts with the photo's own proportions")
        let full = m.viewport.photoSize, own = full.width / full.height
        await drag(canvas(0, 0), canvas(0.25, 0.2))
        var k = m.settings.crop
        report(k.x > 0.1 && abs(k.width - k.height) < 0.005, "crop corner drags and keeps its shape (\(k))")
        for (a, want) in [(AspectPreset.square, 1.0), (.r16x9, 16.0 / 9), (.r65x24, 65.0 / 24), (.r4x3, 4.0 / 3)] {
            await click(spot("aspect " + a.rawValue)); k = m.settings.crop
            report(abs(k.width / k.height * own - want) < 0.01, "\(a.rawValue) crop")
        }
        await click(spot("aspect turn")); k = m.settings.crop
        report(abs(k.width / k.height * own - 0.75) < 0.01, "turning a crop on its side")
        await click(spot("aspect Free")); let was = m.settings.crop
        await drag(canvas(was.x + was.width, was.y + was.height / 2), canvas(was.x + was.width + 0.1, was.y + was.height / 2)); k = m.settings.crop
        report(abs(k.width - was.width - 0.1) < 0.02 && k.height == was.height, "free crop changes one side")
        shot("4-crop")
        await esc(); report(m.tool == .none && m.settings.crop == k, "Esc leaves the crop tool and keeps the crop")
        await key("c", 8, []); report(m.tool == .crop && m.aspect == .free, "C opens the crop tool again")
        m.settings.crop = CropRect(); m.cropsCorners = true; await settle()
        await drag(canvas(0, 0), canvas(0.2, 0.1)); await drag(canvas(1, 1), canvas(0.9, 0.85))
        report(m.settings.corners.map { abs($0.topLeft.x - 0.2) < 0.02 && abs($0.bottomRight.y - 0.85) < 0.02 } == true, "four corners drag on their own")
        shot("4-corners"); await esc(); shot("4-corners-done")
        m.settings.corners = nil; m.settings.distortion.bulge = 70; m.settings.distortion.vertical = 40; m.settings.shape = .oval; m.tool = .crop; await settle(1); shot("4-distort")
        m.tool = .none; m.resetAll(); await settle()

        // Masks
        await key("m", 46, []); report(m.tool == .mask, "M opens masks")
        await click(spot("add Radial gradient"))
        report(m.settings.masks.count == 1 && m.currentMask?.kind == .radial, "radial mask added")
        shot("5-mask-radial")
        let a0 = m.currentMask!.area
        let origin = CGPoint(x: frames["canvas"]?.minX ?? 0, y: frames["canvas"]?.minY ?? 0)
        func inWindow(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + origin.x, y: p.y + origin.y) }
        func handle(_ h: AreaShape.Handle) -> CGPoint { inWindow(AreaShape.current(m)?.handles.first { $0.0 == h }?.1 ?? .zero) }
        let mid = handle(.centre)
        await drag(mid, CGPoint(x: mid.x + 80, y: mid.y + 40))
        report(m.currentMask!.area.x > a0.x + 0.05 && m.currentMask!.area.y > a0.y + 0.03, "mask moves by its middle")
        let edge = handle(.side(1, 0)); await drag(edge, CGPoint(x: edge.x + 50, y: edge.y))
        report(m.currentMask!.area.radiusX > a0.radiusX + 0.03 && m.currentMask!.area.radiusY == a0.radiusY, "mask grows by its edge")
        let top = handle(.turn), c1 = handle(.centre); await drag(top, CGPoint(x: c1.x + (c1.y - top.y), y: c1.y))
        report(abs(m.currentMask!.area.angle - 90) < 4, "mask turns by its knob (\(m.currentMask!.area.angle))")
        m.change { $0.adjust.exposure = 1.2; $0.adjust.temperature = 40 }; await settle(1); shot("5-mask-adjusted")
        await key("d", 2); report(m.settings.masks.count == 2, "⌘D duplicates a mask")
        await key("\u{7f}", 51, []); report(m.settings.masks.count == 1, "Delete removes a mask")
        await key("z", 6); report(m.settings.masks.count == 2, "⌘Z brings it back")
        await key("z", 6, [.command, .shift]); report(m.settings.masks.count == 1, "⇧⌘Z removes it again")
        await click(spot("add Brush")); report(m.painting, "brush is ready at once")
        let undoBefore = m.settings
        await drag(canvas(0.2, 0.6), canvas(0.45, 0.65)); await drag(canvas(0.3, 0.5), canvas(0.3, 0.75))
        report(m.currentMask?.strokes.count == 2 && m.currentMask!.strokes[0].points.count > 8, "painting adds strokes")
        shot("5-mask-brush")
        await key("z", 6); await key("z", 6); report(m.settings == undoBefore, "each stroke is one undo step")
        await click(spot("add Color range")); report(m.pickingColor, "color mask asks for a color")
        await click(canvas(0.5, 0.2)); report(m.currentMask?.color != nil && !m.pickingColor, "clicking picks the color"); await settle(); shot("5-mask-color")
        await click(spot("add Linear gradient")); await click(spot("add Brightness range")); report(m.currentMask?.kind == .brightness, "linear and brightness masks added")
        await esc(); report(m.tool == .none, "Esc leaves masks")
        m.resetAll(); await settle()

        // Blurs
        await click(spot("tool Blur"))
        for k in [Blur.Kind.radial, .tiltShift, .motion, .spin, .zoom, .soft] {
            await click(spot("add " + k.name)); m.changeBlur { $0.amount = 60 }; await settle(0.6)
            report(m.settings.blurs.count == 1 && m.currentBlur?.kind == k, "\(k.name) blur added"); shot("5-blur-\(k.rawValue)")
            if let id = m.selectedBlur { m.deleteBlur(id) }
        }
        await esc(); m.resetAll(); await settle()

        // Grid, rulers and guide lines
        let d = UserDefaults.standard
        d.set(GridKind.off.rawValue, forKey: "grid"); d.set(false, forKey: "rulers"); d.set("px", forKey: "rulerUnit"); await settle(0.3)
        await key("g", 5, []); report(d.string(forKey: "grid") != GridKind.off.rawValue, "G shows the grid")
        await click(spot("rulers button")); report(d.bool(forKey: "rulers"), "Rulers button")
        await drag(CGPoint(x: origin.x + 8, y: origin.y + 300), CGPoint(x: origin.x + 300, y: origin.y + 320))
        report(m.guides.count == 1 && m.guides[0].vertical, "a guide line pulls out of the ruler")
        for g in GridKind.allCases where g != .off { d.set(g.rawValue, forKey: "grid"); await settle(0.2); if g != .centre { shot("5-grid-\(g)") } }
        await drag(CGPoint(x: origin.x + 300, y: origin.y + 320), CGPoint(x: origin.x + 5, y: origin.y + 320))
        report(m.guides.isEmpty, "dragging the line back removes it")
        await click(spot("grid")); for w in NSApp.windows where w.isVisible && w.frame.width < 600 && w.frame.width > 250 { _ = w }; shot("5-grid-popover")
        for w in NSApp.windows where w !== NSApp.mainWindow && w.className.contains("Popover") { w.close() }
        d.set(GridKind.off.rawValue, forKey: "grid"); d.set(false, forKey: "rulers"); await settle(0.5)
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)

        m.tool = .whiteBalance; await settle(0.4); await esc(); report(m.tool == .none, "Esc stops the white balance picker")
        m.tool = .whiteBalance; await settle()
        await click(canvas(0.8, 0.3))
        report(m.settings.whiteBalance != nil && m.tool == .none, "white balance picker")
        m.resetAll(); await settle()

        // Look, presets, copy and paste
        m.settings.exposure = 0.3; m.settings.shadows = 45; m.settings.highlights = -40; m.settings.vibrance = 35
        m.settings.curves.rgb = [CurvePoint(0, 0.04), CurvePoint(0.25, 0.2), CurvePoint(0.75, 0.82), CurvePoint(1, 1)]
        m.settings.grainAmount = 25; m.settings.crop = CropRect(x: 0.05, y: 0.15, width: 0.9, height: 0.7)
        await settle(1)
        let look = m.settings
        m.savePreset(name: "Soft film", groups: SettingsGroup.defaults); await settle()
        report(m.presets.map(\.name) == ["Soft film"], "preset saves")
        await click(spot("before")); report(m.showOriginal, "Before button"); await click(spot("before"))
        await key("c", 8); report(m.canPaste, "⌘C copies the edits")
        m.clipboard.clearContents(); m.refreshPaste()
        await click(spot("copy")); report(m.canPaste, "Copy button")
        shot("5-edited")

        // Switching photos
        await click(spot("photo " + second.lastPathComponent)); await settle(1)
        report(m.source?.url.lastPathComponent == second.lastPathComponent && m.settings == EditSettings(), "clicking another photo opens it")
        await click(spot("paste"))
        report(m.settings.exposure == 0.3 && m.settings.crop.isFull, "Paste button, without the crop")
        await key("z", 6); report(m.settings == EditSettings(), "⌘Z undoes the paste")
        await key("v", 9); report(m.settings.exposure == 0.3, "⌘V pastes the edits")
        shot("6-second")
        await click(spot("photo " + first.lastPathComponent)); await settle(1)
        report(m.source?.url.lastPathComponent == first.lastPathComponent && m.settings == look && m.canUndo, "going back brings edits and undo history back")
        report(m.thumbnails.count == 2, "each photo has a thumbnail")
        let saved = LibraryStore().load()
        report(saved.count == 2 && saved.first { $0.id == m.currentID }?.settings == look, "progress is on disk")

        // Light and dark
        let lookSettings = look
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            NSApp.appearance = NSAppearance(named: look); let n = look == .aqua ? "light" : "dark"
            await settle(0.6); shot("6-\(n)-edit")
            m.add(.radial as Mask.Kind); m.change { $0.adjust.exposure = 0.6 }; await settle(0.8); shot("6-\(n)-mask")
            m.tool = .crop; await settle(0.8); shot("6-\(n)-crop")
            m.tool = .blur; await settle(0.5); shot("6-\(n)-blur"); m.tool = .none
            m.sheet = .export; await settle(1); shot("6-\(n)-export"); m.sheet = nil; await settle(0.6)
            m.settings = lookSettings; m.commit(); await settle()
        }
        NSApp.appearance = nil

        // Export
        for (style, name) in [(FrameOptions.Style.none, "7-export"), (.border, "7-border"), (.polaroid, "8-polaroid")] {
            exportStyle = style
            await click(spot("export")); await settle(0.8)
            report(m.sheet == .export, "Export button, \(style.rawValue)"); shot(name)
            m.sheet = nil; await settle()
        }
        var o = ExportOptions(); o.frame.style = .polaroid; o.frame.paper = .cream; o.longEdge = 1600; o.frame.caption = "By the lake"
        let file = out.appendingPathComponent("exported.jpg")
        m.export(o, to: file); await settle(1)
        report(FileManager.default.fileExists(atPath: file.path), "framed export writes a file")
        m.sheet = .savePreset; await settle(1); shot("9-preset"); m.sheet = nil; await settle()
    }
}
