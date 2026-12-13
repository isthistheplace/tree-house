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
        w.setFrame(NSRect(x: w.frame.minX, y: w.frame.minY, width: 1360, height: 860), display: true)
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
            let r = m.photoRect, f = frames["canvas"] ?? .zero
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
        let fit = m.effectiveZoom
        await key("=", 24); let z1 = m.effectiveZoom
        await key("+", 24, [.command, .shift]); let z2 = m.effectiveZoom
        report(z1 > fit && z2 > z1, "⌘= and ⌘+ zoom in (\(fit), \(z1), \(z2))")
        shot("3-zoom")
        await key("-", 27); report(m.effectiveZoom == z1, "⌘− zooms out")
        await key("-", 27); await key("-", 27); report(m.zoom == .fit, "zooming out stops when the photo fits")
        await click(canvas(0.25, 0.25), count: 2)
        report(m.zoom == .full && abs(m.center.x - 0.25) < 0.03, "double-click zooms to the spot \(m.center)")
        let old = m.center
        await drag(CGPoint(x: 700, y: 500), CGPoint(x: 600, y: 450))
        report(m.center.x > old.x && m.center.y > old.y, "dragging pans")
        m.zoom = .fit; await settle(0.5)

        report(m.settings == EditSettings(), "zooming and panning change no settings (exposure \(m.settings.exposure), contrast \(m.settings.contrast))")

        // Tools
        for p in ["panel Light", "panel White balance"] { await click(spot(p)) } // fold these to bring the curve into view
        await drag(spot("curve", 0.5, 0.2), spot("curve", 0.4, 0.15))
        shot("4-curve")
        report(m.settings.curves.rgb.count == 3, "dragging on the curve adds a point")
        await click(spot("curve", 0.4, 0.15), count: 2)
        report(m.settings.curves.isIdentity, "double-clicking a curve point removes it")
        report(m.settings == EditSettings(), "folding panels changes no settings (exposure \(m.settings.exposure), contrast \(m.settings.contrast))")
        m.tool = .crop; await settle()
        await drag(canvas(0, 0), canvas(0.25, 0.2))
        let k = m.settings.crop
        report(abs(k.x - 0.25) < 0.02 && abs(k.y - 0.2) < 0.02, "crop corner drags")
        shot("4-crop")
        m.settings.crop = CropRect(); m.tool = .whiteBalance; await settle()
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
        await click(spot("copy")); report(m.canPaste, "Copy button")
        shot("5-edited")

        // Switching photos
        await click(spot("photo " + second.lastPathComponent)); await settle(1)
        report(m.source?.url.lastPathComponent == second.lastPathComponent && m.settings == EditSettings(), "clicking another photo opens it")
        await click(spot("paste"))
        report(m.settings.exposure == 0.3 && m.settings.crop.isFull, "Paste button, without the crop")
        shot("6-second")
        await click(spot("photo " + first.lastPathComponent)); await settle(1)
        report(m.source?.url.lastPathComponent == first.lastPathComponent && m.settings == look && m.canUndo, "going back brings edits and undo history back")
        report(m.thumbnails.count == 2, "each photo has a thumbnail")
        let saved = LibraryStore().load()
        report(saved.count == 2 && saved.first { $0.id == m.currentID }?.settings == look, "progress is on disk")

        // Export
        for (style, name) in [(FrameOptions.Style.none, "7-export"), (.polaroid, "8-polaroid")] {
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
