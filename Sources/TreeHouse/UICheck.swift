import AppKit
import PhotoCore
import SwiftUI

/// Developer aid: `Safelight --ui-check photo.jpg second.jpg outputFolder` drives the real
/// window through the main features, saves pictures of it, and quits.
@MainActor
enum UICheck {
    static func runIfRequested() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--ui-check"), a.count > i + 3 else { return }
        let urls = a[(i + 1)...(i + 3)].map { URL(fileURLWithPath: $0) }
        Task { await run(urls[0], urls[1], urls[2]); NSApp.terminate(nil) }
    }

    private static func run(_ first: URL, _ second: URL, _ out: URL) async {
        let m = EditorModel.shared
        m.clipboard = NSPasteboard(name: NSPasteboard.Name("safelight-check-\(UUID().uuidString)"))
        func settle(_ s: Double = 0.7) async {
            try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
            while m.isLoading || m.isRendering || m.isExporting { try? await Task.sleep(nanoseconds: 50_000_000) }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        func shot(_ name: String) {
            for w in NSApp.windows where w.isVisible && w.frame.width > 100 {
                let suffix = w.isSheet ? "-sheet" : ""
                guard let id = CGWindowID(exactly: w.windowNumber),
                      let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming]) else { print("no image of \(name)"); continue }
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                    .write(to: out.appendingPathComponent(name + suffix + ".png"))
            }
        }
        func report(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)") }

        await settle(); shot("1-empty")
        m.open(first); await settle(1); shot("2-open")
        report(m.rendered != nil, "photo opens")
        await mouse(m, settle, report)
        m.resetAll(); await settle(); m.open(first); await settle(1)

        m.settings.exposure = 0.3; m.settings.shadows = 45; m.settings.highlights = -40; m.settings.vibrance = 35
        m.settings.curves.rgb = [CurvePoint(0, 0.04), CurvePoint(0.25, 0.2), CurvePoint(0.75, 0.82), CurvePoint(1, 1)]
        m.settings.grainAmount = 35; m.settings.vignette = -30
        await settle(1); shot("3-edited")
        let edited = m.settings
        m.undo(); await settle(); report(m.settings == EditSettings(), "undo")
        m.redo(); await settle(); report(m.settings == edited, "redo")
        m.showOriginal = true; await settle(); shot("4-before"); m.showOriginal = false

        m.tool = .crop; m.settings.straighten = 4
        m.settings.crop = CropRect(x: 0.1, y: 0.1, width: 0.7, height: 0.7); await settle(1); shot("5-crop")
        m.tool = .none; await settle()
        m.zoom = .full; await settle(); shot("6-zoom"); m.zoom = .fit

        m.sheet = .export; await settle(1); shot("7-export"); m.sheet = nil; await settle()
        let file = out.appendingPathComponent("exported.jpg")
        m.export(ExportOptions(), to: file); await settle(1); shot("8-exported")
        report(FileManager.default.fileExists(atPath: file.path), "export writes a file")

        m.sheet = .savePreset; await settle(1); shot("9-preset"); m.sheet = nil; await settle()
        let before = m.presets.count
        m.savePreset(name: "UI check", groups: SettingsGroup.defaults)
        report(m.presets.count == before + 1, "preset saves")
        let preset = m.presets.first { $0.name == "UI check" }!

        m.copyEdits()
        m.open(second); await settle(1)
        m.pasteEdits(); await settle(1); shot("10-pasted")
        report(m.settings.exposure == 0.3 && m.settings.grainAmount == 35 && m.settings.crop.isFull, "paste onto a second photo, without the crop")
        m.resetAll(); report(m.settings == EditSettings(), "reset")
        m.apply(preset); report(m.settings.vibrance == 35, "preset applies")
        m.delete(preset); report(m.presets.count == before, "preset deletes")

        m.open(first); await settle(1)
        report(m.settings.straighten == 4 && m.settings.exposure == 0.3, "edits are still there after reopening")
    }

    /// Real mouse events through the window. Panel positions match the default window size.
    private static func mouse(_ m: EditorModel, _ settle: (Double) async -> Void, _ report: (Bool, String) -> Void) async {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 900 }) else { return report(false, "window found") }
        w.setFrame(NSRect(x: w.frame.minX, y: w.frame.minY, width: 1360, height: 860), display: true)
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
        await settle(0.7)
        let top = w.frame.height - w.contentLayoutRect.height // toolbar
        func post(_ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int) {
            if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: w.frame.height - p.y), modifierFlags: [],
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
            await settle(0.6)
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
        func canvas(_ x: Double, _ y: Double) -> CGPoint { // 0...1 on the photo to window points
            let r = m.photoRect
            return CGPoint(x: 201 + r.minX + x * r.width, y: top + r.minY + y * r.height)
        }

        await click(CGPoint(x: 1039, y: 22))
        report(m.showOriginal, "mouse: Before button"); m.showOriginal = false
        await click(CGPoint(x: 1228, y: 22))
        report(m.canPaste && m.notice != nil, "mouse: Copy button")
        m.settings.contrast = 10; await settle(0.6)
        await click(CGPoint(x: 1259, y: 22))
        report(m.settings.contrast == 0, "mouse: Paste button")
        m.undo(); m.undo(); await settle(0.5)

        await drag(CGPoint(x: 1210, y: 483), CGPoint(x: 1250, y: 483))
        report(m.settings.exposure > 0.5, "mouse: exposure slider drags (\(m.settings.exposure))")
        m.undo(); await settle(0.5)
        report(m.settings.exposure == 0 && !m.canUndo, "mouse: one drag is one undo step")

        await drag(CGPoint(x: 1200, y: 790), CGPoint(x: 1180, y: 770))
        report(m.settings.curves.rgb.count == 3, "mouse: dragging on the curve adds a point \(m.settings.curves.rgb.map { [$0.x, $0.y] })")
        await click(CGPoint(x: 1180, y: 770), count: 2)
        report(m.settings.curves.isIdentity, "mouse: double-clicking a point removes it \(m.settings.curves.rgb.count)")

        m.tool = .crop; await settle(0.7)
        await drag(canvas(0, 0), canvas(0.25, 0.2))
        let c = m.settings.crop
        report(abs(c.x - 0.25) < 0.02 && abs(c.y - 0.2) < 0.02 && abs(c.x + c.width - 1) < 0.001, "mouse: crop corner drags \(c)")
        await drag(canvas(0.6, 0.6), canvas(0.5, 0.5))
        report(abs(m.settings.crop.x - 0.15) < 0.02 && abs(m.settings.crop.width - c.width) < 0.001, "mouse: crop moves \(m.settings.crop)")
        m.settings.crop = CropRect(); m.tool = .none; await settle(0.7)

        m.tool = .whiteBalance; await settle(0.3)
        await click(canvas(0.8, 0.3))
        report(m.settings.whiteBalance != nil && m.tool == .none, "mouse: white balance picker")

        await click(canvas(0.25, 0.25), count: 2)
        report(m.zoom == .full && abs(m.center.x - 0.25) < 0.02, "mouse: double-click zooms to the spot \(m.center)")
        let old = m.center
        await drag(CGPoint(x: 700, y: 500), CGPoint(x: 600, y: 450))
        report(m.center.x > old.x && m.center.y > old.y, "mouse: dragging pans \(m.center)")
        m.zoom = .fit; await settle(0.5)
    }
}
