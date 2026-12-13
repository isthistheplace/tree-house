import CoreImage
import Foundation
import ImageIO
@testable import PhotoCore
import UniformTypeIdentifiers

// Self-tests for the image engine. Run with: ./check.sh
// Pass RAW or other photos as arguments to also run them through the full pipeline.

var failures = 0
func check(_ ok: Bool, _ name: String, _ detail: String = "") {
    print(ok ? "  ok   \(name)" : "  FAIL \(name) \(detail)")
    if !ok { failures += 1 }
}
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("treehouse-check-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }

let renderer = Renderer()

/// Writes an sRGB PNG from a function of x and y.
func makePhoto(_ name: String, _ w: Int, _ h: Int, orientation: Int = 1, type: UTType = .png,
               _ f: (Int, Int) -> (Double, Double, Double)) throws -> URL {
    var d = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w {
        let c = f(x, y), i = (y * w + x) * 4
        d[i] = UInt8(c.0 * 255); d[i + 1] = UInt8(c.1 * 255); d[i + 2] = UInt8(c.2 * 255)
    } }
    let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                     provider: CGDataProvider(data: Data(d) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let url = tmp.appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, [
        kCGImagePropertyOrientation: orientation,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "TestCam"],
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.0, kCGImagePropertyGPSLatitudeRef: "N"],
    ] as CFDictionary)
    CGImageDestinationFinalize(dest)
    return url
}

struct Pixels {
    let w: Int, h: Int, d: [Float]
    func at(_ x: Int, _ y: Int) -> (Double, Double, Double) { // top-left origin
        let i = (y * w + x) * 4
        return (Double(d[i]), Double(d[i + 1]), Double(d[i + 2]))
    }
}
func pixels(_ src: PhotoSource, _ s: EditSettings, scale: CGFloat = 1) -> Pixels {
    let out = Pipeline.render(renderer.decoded(src, scale: scale, settings: s)!, source: src, settings: s, scale: scale)
    let w = Int(out.extent.width), h = Int(out.extent.height)
    var d = [Float](repeating: 0, count: w * h * 4)
    renderer.context.render(out, toBitmap: &d, rowBytes: w * 16, bounds: out.extent, format: .RGBAf,
                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return Pixels(w: w, h: h, d: d)
}
func near(_ a: Double, _ b: Double, _ tol: Double = 0.02) -> Bool { abs(a - b) <= tol }
func edit(_ f: (inout EditSettings) -> Void) -> EditSettings { var s = EditSettings(); f(&s); return s }

print("Engine")
let ramp = try PhotoSource(url: makePhoto("ramp.png", 256, 16) { x, _ in let v = Double(x) / 255; return (v, v, v) })
let plain = pixels(ramp, EditSettings())
check(near(plain.at(128, 8).0, 128.0 / 255, 0.004) && near(plain.at(20, 8).0, 20.0 / 255, 0.004), "no edits leaves the photo unchanged", "\(plain.at(128, 8))")
check(near(pow(pixels(ramp, edit { $0.exposure = 1 }).at(100, 8).0 / plain.at(100, 8).0, 2.3), 2, 0.25), "exposure +1 doubles the light")

let sliders: [(String, WritableKeyPath<EditSettings, Double>, Int)] = [
    ("highlights", \.highlights, 210), ("shadows", \.shadows, 45), ("whites", \.whites, 235), ("blacks", \.blacks, 15)]
for (name, key, x) in sliders {
    let up = pixels(ramp, edit { $0[keyPath: key] = 100 }), down = pixels(ramp, edit { $0[keyPath: key] = -100 })
    check(up.at(x, 8).0 > plain.at(x, 8).0 + 0.01 && down.at(x, 8).0 < plain.at(x, 8).0 - 0.01, "\(name) moves its tones both ways",
          "\(down.at(x, 8).0) \(plain.at(x, 8).0) \(up.at(x, 8).0)")
    for (dir, p) in [("+", up), ("-", down)] {
        let v = (0..<256).map { p.at($0, 8).0 }
        check(zip(v, v.dropFirst()).allSatisfy { $1 >= $0 - 0.003 }, "\(name) \(dir)100 never reverses tones")
    }
}
let con = pixels(ramp, edit { $0.contrast = 60 })
check(con.at(60, 8).0 < plain.at(60, 8).0 && con.at(200, 8).0 > plain.at(200, 8).0, "contrast darkens darks and lifts lights")

// Light and dark halves with fine stripes: clarity deepens the stripes, shadows leave the edge clean.
let scene = try PhotoSource(url: makePhoto("scene.png", 800, 200) { x, _ in
    let v = (x < 400 ? 0.2 : 0.8) + (x / 6 % 2 == 0 ? 0.03 : -0.03); return (v, v, v) })
func stripe(_ p: Pixels) -> Double { abs(p.at(603, 100).0 - p.at(609, 100).0) }
let sc0 = pixels(scene, EditSettings()), sc1 = pixels(scene, edit { $0.clarity = 80 }), sc2 = pixels(scene, edit { $0.clarity = -80 })
check(stripe(sc1) > stripe(sc0) * 1.3 && stripe(sc2) < stripe(sc0) * 0.8, "clarity changes local contrast", "\(stripe(sc2)) \(stripe(sc0)) \(stripe(sc1))")
let lifted = pixels(scene, edit { $0.shadows = 80 })
func pair(_ p: Pixels, _ x: Int) -> Double { (p.at(x, 100).0 + p.at(x + 6, 100).0) / 2 }
check(pair(lifted, 100) > pair(sc0, 100) + 0.05 && abs(pair(lifted, 387) - pair(lifted, 99)) < 0.03 && abs(pair(lifted, 411) - pair(lifted, 699)) < 0.03,
      "lifting shadows leaves no halo at edges", "\(pair(lifted, 99)) \(pair(lifted, 387)) | \(pair(lifted, 411)) \(pair(lifted, 699))")

let curve = edit { $0.curves.rgb = [CurvePoint(0, 0), CurvePoint(0.5, 0.75), CurvePoint(1, 1)] }
check(near(pixels(ramp, curve).at(128, 8).0, 0.75, 0.02), "tone curve hits its control point", "\(pixels(ramp, curve).at(128, 8))")
let redCurve = pixels(ramp, edit { $0.curves.red = [CurvePoint(0, 0), CurvePoint(0.5, 0.7), CurvePoint(1, 1)] }).at(128, 8)
check(redCurve.0 > redCurve.1 + 0.1, "red curve only lifts red", "\(redCurve)")
let m = CurveMath([CurvePoint(0, 0), CurvePoint(0.4, 0.1), CurvePoint(0.5, 0.9), CurvePoint(1, 1)])
let cv = (0...500).map { m.value(at: Double($0) / 500) }
check(zip(cv, cv.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 }, "steep curves do not overshoot")

let swatch = try PhotoSource(url: makePhoto("swatch.png", 64, 64) { x, _ in x < 32 ? (0.6, 0.45, 0.45) : (0.9, 0.15, 0.1) })
func spread(_ c: (Double, Double, Double)) -> Double { max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }
let s0 = pixels(swatch, EditSettings()), grey = pixels(swatch, edit { $0.saturation = -100 }), vib = pixels(swatch, edit { $0.vibrance = 80 })
check(spread(grey.at(50, 30)) < 0.01, "saturation -100 is black and white", "\(grey.at(50, 30))")
let mutedGain = spread(vib.at(10, 30)) / spread(s0.at(10, 30)), strongGain = spread(vib.at(50, 30)) / spread(s0.at(50, 30))
check(mutedGain > 1.1 && mutedGain > strongGain, "vibrance favours muted colors", "\(mutedGain) \(strongGain)")
let hueShift = pixels(swatch, edit { $0.bands[0].hue = 100 }).at(50, 30)
check(hueShift.1 > s0.at(50, 30).1 + 0.05, "color mixer turns red toward orange", "\(hueShift)")
check(pixels(swatch, edit { $0.bands[5].saturation = -100 }).at(50, 30).0 == s0.at(50, 30).0, "mixer leaves other colors alone")

let ref = ramp.asShot
let warm = pixels(ramp, edit { $0.whiteBalance = WhiteBalance(temperature: 9000, tint: 0, reference: ref) }).at(128, 8)
check(warm.0 > warm.2 + 0.03, "higher temperature is warmer", "\(warm)")
let cast = try PhotoSource(url: makePhoto("cast.png", 64, 64) { _, _ in (0.6, 0.5, 0.38) })
if let wb = renderer.whiteBalance(neutralAt: CGPoint(x: 0.5, y: 0.5), source: cast, settings: EditSettings()) {
    let c = pixels(cast, edit { $0.whiteBalance = wb }).at(30, 30)
    check(spread(c) < 0.02, "white balance picker neutralises a color cast", "\(wb) \(c)")
} else { check(false, "white balance picker neutralises a color cast", "no result") }

let flat = try PhotoSource(url: makePhoto("flat.png", 600, 400) { _, _ in (0.5, 0.5, 0.5) })
func stats(_ p: Pixels) -> (mean: Double, sd: Double) {
    let v = stride(from: 0, to: p.d.count, by: 4).map { Double(p.d[$0]) }
    let mean = v.reduce(0, +) / Double(v.count)
    return (mean, (v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(v.count)).squareRoot())
}
let g1 = stats(pixels(flat, edit { $0.grainAmount = 30; $0.grainSize = 100 })), g2 = stats(pixels(flat, edit { $0.grainAmount = 90; $0.grainSize = 100 }))
check(g1.sd > 0.002 && g2.sd > g1.sd * 2 && near(g2.mean, 0.5, 0.02), "grain adds texture without changing brightness", "\(g1) \(g2)")
let vig = pixels(flat, edit { $0.vignette = -60 })
check(vig.at(2, 2).0 < 0.4 && near(vig.at(300, 200).0, 0.5, 0.01), "vignette darkens only the edges")

print("Geometry")
func quad(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> (Double, Double, Double) {
    x < w / 2 ? (y < h / 2 ? (1, 0, 0) : (0, 0, 1)) : (y < h / 2 ? (0, 1, 0) : (1, 1, 1))
}
let quads = try PhotoSource(url: makePhoto("quads.png", 60, 40) { quad($0, $1, 60, 40) })
let cw = pixels(quads, edit { $0.rotate(clockwise: true) })
check(cw.w == 40 && cw.h == 60 && cw.at(5, 5).2 > 0.9 && cw.at(5, 5).0 < 0.1 && cw.at(35, 5).0 > 0.9, "rotate clockwise", "\(cw.w)x\(cw.h) \(cw.at(5, 5))")
let fl = pixels(quads, edit { $0.flip() })
check(fl.at(5, 5).1 > 0.9, "flip mirrors left and right")
let flr = pixels(quads, edit { $0.flip(); $0.rotate(clockwise: true) })
check(flr.at(35, 5).1 > 0.9, "rotating a flipped photo still turns clockwise", "\(flr.at(35, 5))")
let cropS = edit { $0.crop = CropRect(x: 0.5, y: 0, width: 0.5, height: 0.5) }
let cr = pixels(quads, cropS)
check(cr.w == 30 && cr.h == 20 && cr.at(15, 10).1 > 0.9 && cr.at(15, 10).0 < 0.1, "crop keeps the chosen corner", "\(cr.w)x\(cr.h) \(cr.at(15, 10))")
var rc = cropS; rc.rotate(clockwise: true)
let rcp = pixels(quads, rc)
check(rcp.w == 20 && rcp.h == 30 && rcp.at(10, 15).1 > 0.9 && rcp.at(10, 15).0 < 0.1, "crop follows rotation")
let st = pixels(flat, edit { $0.straighten = 20 })
check(st.w == 600 && st.h == 400 && near(st.at(0, 0).0, 0.5, 0.01) && near(st.at(599, 399).0, 0.5, 0.01), "straighten leaves no empty corners")
let tilt = try PhotoSource(url: makePhoto("tilt.png", 200, 200) { x, y in abs(y - 100) < 3 ? (1, 1, 1) : (0, 0, 0) })
let tp = pixels(tilt, edit { $0.straighten = 10 })
func brightRow(_ x: Int) -> Int { (0..<200).max { tp.at(x, $0).1 < tp.at(x, $1).1 }! }
check(brightRow(180) > brightRow(20) + 10, "positive straighten turns clockwise", "\(brightRow(20)) \(brightRow(180))")
let turned = try PhotoSource(url: makePhoto("exif6.jpg", 60, 40, orientation: 6, type: .jpeg) { quad($0, $1, 60, 40) })
check(turned.fullSize == CGSize(width: 40, height: 60), "camera orientation is respected", "\(turned.fullSize)")

var boxOK = true, ratioOK = true
for hx in -1...1 { for hy in -1...1 { for d in [(-2.0, -2.0), (2, 2), (0.1, -0.2), (-0.15, 0.05), (2, -2)] {
    for ratio in [nil, 0.5, 1.0, 2.2] as [Double?] {
        var c0 = CropRect(x: 0.2, y: 0.3, width: 0.4, height: 0.3)
        if let ratio { c0 = CropMath.fit(c0, ratio: ratio) }
        let c = CropMath.drag(c0, hx: hx, hy: hy, dx: d.0, dy: d.1, ratio: ratio)
        if c.x < 0 || c.y < 0 || c.x + c.width > 1 + 1e-9 || c.y + c.height > 1 + 1e-9 || c.width <= 0 || c.height <= 0 { boxOK = false }
        if let ratio, abs(c.width / c.height - ratio) > 1e-6 { ratioOK = false }
    } } } }
check(boxOK, "crop drags stay inside the photo")
check(ratioOK, "crop drags keep a locked shape")

print("Preview")
let half = pixels(flat, edit { $0.contrast = 30; $0.shadows = 40 }, scale: 0.5)
check(half.w == 300 && half.h == 200, "preview scales down")
let v = renderer.view(quads, settings: EditSettings(), zoom: 1, region: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5))!
check(v.image.width == 30 && v.image.height == 20 && v.region.minY == 0, "zoomed view renders only the visible part")

print("Export")
for f in ExportOptions.Format.allCases {
    var o = ExportOptions(); o.format = f; o.longEdge = 300
    let url = tmp.appendingPathComponent("out.\(f.fileExtension)")
    do {
        try Exporter.export(turned, settings: EditSettings(), options: o, to: url, context: renderer.context)
        try Exporter.export(flat, settings: edit { $0.crop = CropRect(x: 0, y: 0, width: 0.5, height: 1); $0.grainAmount = 10 }, options: o, to: url, context: renderer.context)
        let p = try PhotoSource(url: url)
        let model = (p.properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String
        check(p.fullSize == CGSize(width: 225, height: 300) && model == "TestCam", "\(f.rawValue) export", "\(p.fullSize) \(model ?? "no model")")
        check(p.properties[kCGImagePropertyGPSDictionary] == nil, "\(f.rawValue) export leaves out location")
    } catch { check(false, "\(f.rawValue) export", "\(error)") }
}
let before = try Data(contentsOf: flat.url)
let replaced = (try? Exporter.export(flat, settings: EditSettings(), options: ExportOptions(), to: flat.url, context: renderer.context)) != nil
let after = try Data(contentsOf: flat.url)
check(!replaced && before == after, "export refuses to replace the original")

print("Frames")
for (style, color) in [(FrameOptions.Style.border, FrameOptions.Paper.white), (.polaroid, .cream), (.border, .black)] {
    var o = ExportOptions(); o.format = .png; o.longEdge = 500
    o.frame.style = style; o.frame.paper = color; o.frame.width = 10; o.frame.caption = "Summer 2026"
    let url = tmp.appendingPathComponent("frame.png")
    let shot = try PhotoSource(url: makePhoto("red.png", 600, 400) { _, _ in (0.8, 0.1, 0.1) })
    try Exporter.export(shot, settings: EditSettings(), options: o, to: url, context: renderer.context)
    let p = try PhotoSource(url: url), px = pixels(p, EditSettings())
    let edge = px.at(2, 2), mid = px.at(px.w / 2, px.h / 3)
    let want = o.frame.paper.rgb
    check(abs(max(px.w, px.h) - 500) <= 2 && near(edge.0, want.0) && near(edge.2, want.2) && mid.0 > 0.7 && mid.1 < 0.2, "\(style.rawValue) frame, \(color.rawValue)", "\(px.w)x\(px.h) \(edge) \(mid)")
    // Photo rows in the middle column: the frame is even for borders and deeper below for polaroids.
    let reds = (0..<px.h).filter { px.at(20 + px.w / 10, $0).1 < 0.2 && px.at(20 + px.w / 10, $0).0 > 0.7 }
    let above = reds.first!, below = px.h - 1 - reds.last!
    check(style == .border ? abs(above - below) <= 1 : below > above * 3, "\(style.rawValue) margins", "\(above) \(below)")
    let ink = (reds.last! + 2..<px.h).contains { y in (0..<px.w).contains { abs(px.at($0, y).1 - want.1) > 0.3 } }
    check(ink == (style == .polaroid), "caption appears only on the polaroid")
}

print("Smooth color")
/// A dark, slightly colored gradient saved with 16 bits, like the shadows of a RAW file.
func gradient16(_ name: String, _ w: Int, _ h: Int, _ lo: Double, _ hi: Double) throws -> URL {
    var d = [UInt16](repeating: .max, count: w * h * 4)
    for y in 0..<h { for x in 0..<w {
        let v = lo + (hi - lo) * Double(x) / Double(w - 1), i = (y * w + x) * 4
        d[i] = UInt16(v * 65535); d[i + 1] = UInt16(v * 0.96 * 65535); d[i + 2] = UInt16(v * 1.05 * 65535)
    } }
    let cg = CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                     provider: CGDataProvider(data: d.withUnsafeBytes { Data($0) } as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let url = tmp.appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil); CGImageDestinationFinalize(dest)
    return url
}
/// Largest gap, in 8-bit steps, between a gradient and its ideal after averaging small blocks (as the eye does).
func worstStep(_ p: Pixels, _ ideal: Pixels) -> Double {
    var worst = 0.0
    for c in 0..<3 { for bx in stride(from: 32, to: p.w - 48, by: 16) {
        var a = 0.0, b = 0.0
        for y in 0..<p.h { for x in bx..<bx + 16 { a += Double(p.d[(y * p.w + x) * 4 + c]); b += Double(ideal.d[(y * p.w + x) * 4 + c]) } }
        worst = max(worst, abs(a - b) / Double(16 * p.h) * 255)
    } }
    return worst
}
func asPixels(_ cg: CGImage) -> Pixels {
    let i = CIImage(cgImage: cg)
    var d = [Float](repeating: 0, count: cg.width * cg.height * 4)
    renderer.context.render(i, toBitmap: &d, rowBytes: cg.width * 16, bounds: i.extent, format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return Pixels(w: cg.width, h: cg.height, d: d)
}
let dark = try PhotoSource(url: gradient16("dark.png", 1024, 64, 0.03, 0.09))
let moody = edit { $0.contrast = 20; $0.shadows = 25; $0.vibrance = 30; $0.clarity = 10; $0.curves.rgb = [CurvePoint(0, 0.01), CurvePoint(0.3, 0.28), CurvePoint(1, 1)] }
let ideal = pixels(dark, moody)
let idealRow = (0..<1024).map { ideal.at($0, 32).1 }
check(Set(idealRow.map { Int($0 * 60000) }).count > 600, "edits keep far more than 8 bits of precision", "\(Set(idealRow.map { Int($0 * 60000) }).count)")
let screen = asPixels(renderer.view(dark, settings: moody, zoom: 1, region: CGRect(x: 0, y: 0, width: 1, height: 1), display: CGColorSpace(name: CGColorSpace.sRGB)!)!.image)
check(worstStep(screen, ideal) < 0.2, "preview gradient has no bands", "\(worstStep(screen, ideal))")
let monitor = CGColorSpace(name: CGColorSpace.adobeRGB1998)!
check(renderer.view(dark, settings: moody, zoom: 1, region: CGRect(x: 0, y: 0, width: 1, height: 1), display: monitor)!.image.colorSpace == monitor, "preview renders straight into the screen's colors")
for f in ExportOptions.Format.allCases {
    var o = ExportOptions(); o.format = f
    let url = tmp.appendingPathComponent("smooth.\(f.fileExtension)")
    try Exporter.export(dark, settings: moody, options: o, to: url, context: renderer.context)
    let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
    let depth = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])?[kCGImagePropertyDepth] as? Int ?? 0
    let saved = asPixels(CGImageSourceCreateImageAtIndex(src, 0, nil)!)
    let w = worstStep(saved, ideal)
    // JPEG's own color math adds a small even offset, so also check that the dithering survived compression.
    let grainy = stride(from: 64, to: 960, by: 64).allSatisfy { x in Set((x..<x + 8).flatMap { i in (8..<16).map { saved.at(i, $0).1 } }).count > 1 }
    check(w < (f == .jpeg ? 0.6 : 0.3) && grainy && depth >= (f == .jpeg ? 8 : f == .heic ? 10 : 16), "\(f.rawValue) export gradient has no bands", "\(w) depth \(depth)")
    print(String(format: "         worst error %.2f of one step, %d-bit", w, depth))
}
// An 8-bit gradient, strongly brightened: its steps must not become bands.
let coarse = try PhotoSource(url: makePhoto("coarse.png", 1024, 64) { x, _ in let v = (0.05 + 0.1 * Double(x) / 1023) + 0.5 / 255; return (v, v, v) })
let pushed = pixels(coarse, edit { $0.exposure = 2 })
let rowP = (0..<1024).map { pushed.at($0, 32).0 * 255 }
let jumps = zip(rowP, rowP.dropFirst()).map { $1 - $0 }
check(jumps[40..<980].max()! < 0.9, "brightening an 8-bit photo does not reveal steps", "\(jumps[40..<980].max()!)")
let tops = pixels(ramp, edit { $0.exposure = 1.5 })
check(tops.at(200, 8).0 < tops.at(228, 8).0 - 0.004 && tops.at(228, 8).0 < tops.at(250, 8).0 - 0.002, "brightening keeps detail in highlights", "\(tops.at(200, 8).0) \(tops.at(228, 8).0) \(tops.at(250, 8).0)")
let reds = try PhotoSource(url: makePhoto("reds.png", 256, 16) { x, _ in (0.5 + 0.5 * Double(x) / 255, 0.2, 0.2) })
let vivid = pixels(reds, edit { $0.saturation = 100 })
let rv = stride(from: 10, to: 250, by: 20).map { vivid.at($0, 8).0 }
check(zip(rv, rv.dropFirst()).allSatisfy { $1 > $0 + 0.002 }, "full saturation keeps shading in strong colors", "\(rv)")
let hist = renderer.view(flat, settings: EditSettings(), zoom: 1, region: CGRect(x: 0, y: 0, width: 1, height: 1))!.histogram
check((126...129).contains(hist.brightness.firstIndex(of: 1) ?? 0), "brightness histogram peaks at mid grey")

print("Saved settings")
var full = edit { $0.exposure = 1.5; $0.grainAmount = 20; $0.crop = CropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5); $0.curves.blue = curve.curves.rgb }
full.whiteBalance = WhiteBalance(temperature: 5000, tint: 5, reference: ref)
let store = EditStore(fallback: tmp.appendingPathComponent("fallback"))
try store.save(full, for: flat.url)
check(try store.load(for: flat.url) == full, "edits reload exactly")
let locked = tmp.appendingPathComponent("locked"); try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
try store.save(full, for: locked.appendingPathComponent("a.jpg"))
check(try store.load(for: locked.appendingPathComponent("a.jpg")) == full, "edits save when the photo folder is read-only")
let lib = LibraryStore(folder: tmp.appendingPathComponent("library"))
let movable = try makePhoto("movable.png", 8, 8) { _, _ in (0, 0, 0) }
var entry = LibraryEntry(url: movable); entry.settings = full
try lib.save([entry])
check(lib.load() == [entry], "photo list reloads exactly")
let newPlace = locked.deletingLastPathComponent().appendingPathComponent("renamed.png")
try FileManager.default.moveItem(at: movable, to: newPlace)
check(lib.load()[0].locate()?.lastPathComponent == "renamed.png", "a renamed photo is found again")
try FileManager.default.removeItem(at: newPlace)
check(lib.load()[0].locate() == nil, "a missing photo is reported as missing")
try Data("junk".utf8).write(to: lib.file)
let reread = lib.load()
check(try reread.isEmpty && FileManager.default.contentsOfDirectory(atPath: lib.folder.path).contains { $0.hasPrefix("Photos-unreadable") }, "a damaged list is set aside, not overwritten")
let pasted = EditSettings().applying(full, groups: SettingsGroup.defaults, for: ref)
check(pasted.exposure == 1.5 && pasted.crop.isFull && pasted.whiteBalance?.temperature == 5000, "paste applies edits but not the crop")
let presets = PresetStore(folder: tmp.appendingPathComponent("presets"))
let preset = Preset(name: "Film", bundle: SettingsBundle(settings: full, groups: [.effects]))
try presets.save(preset)
let loaded = presets.all()
check(loaded == [preset] && loaded[0].bundle.settings.exposure == 0 && loaded[0].bundle.settings.grainAmount == 20, "preset stores only the chosen parts")
let raw5 = PhotoSource.AsShot(temperature: 5200, tint: 10, isRaw: true)
let moved = WhiteBalance(temperature: 6500, tint: 10, reference: raw5).adapted(to: ref)
check(moved.temperature > 7500 && moved.tint == 0, "warming a RAW carries over to a JPEG as warming", "\(moved)")
let old = try JSONDecoder().decode(EditSettings.self, from: Data(#"{"exposure":0.5}"#.utf8))
check(old.exposure == 0.5 && old.grainSize == 25, "older saved files still open")

for path in CommandLine.arguments.dropFirst() {
    print("File \(path)")
    do {
        let p = try PhotoSource(url: URL(fileURLWithPath: path))
        print("  size \(p.fullSize), raw \(p.isRaw), as shot \(Int(p.asShot.temperature)) K tint \(Int(p.asShot.tint))")
        var s = EditSettings()
        func time(_ n: String, _ f: () -> Void) { let t = Date(); f(); print(String(format: "  %@: %.0f ms", n, -t.timeIntervalSinceNow * 1000)) }
        let z = 1600 / max(p.fullSize.width, p.fullSize.height), all = CGRect(x: 0, y: 0, width: 1, height: 1)
        time("first preview") { _ = renderer.view(p, settings: s, zoom: z, region: all) }
        s.shadows = 40; s.clarity = 20; s.vibrance = 30; s.grainAmount = 30; s.curves = curve.curves
        time("tone/color change") { _ = renderer.view(p, settings: s, zoom: z, region: all) }
        s.shadows = 45
        time("tone/color change again") { _ = renderer.view(p, settings: s, zoom: z, region: all) }
        s.exposure = 0.5
        time("exposure change") { _ = renderer.view(p, settings: s, zoom: z, region: all) }
        s.exposure = 0.6
        time("exposure change again") { _ = renderer.view(p, settings: s, zoom: z, region: all) }
        time("100% view") { _ = renderer.view(p, settings: s, zoom: 1, region: CGRect(x: 0.4, y: 0.4, width: 0.25, height: 0.25)) }
        if p.isRaw {
            let a = pixels(p, edit { $0.whiteBalance = WhiteBalance(temperature: 3500, tint: p.asShot.tint, reference: p.asShot) }, scale: z)
            let b = pixels(p, edit { $0.whiteBalance = WhiteBalance(temperature: 8000, tint: p.asShot.tint, reference: p.asShot) }, scale: z)
            let ca = a.at(a.w / 2, a.h / 2), cb = b.at(b.w / 2, b.h / 2)
            check(cb.0 / max(cb.2, 1e-3) > ca.0 / max(ca.2, 1e-3), "RAW white balance warms", "\(ca) \(cb)")
        }
        let out = tmp.appendingPathComponent("file.jpg")
        time("full export") { do { try Exporter.export(p, settings: s, options: ExportOptions(), to: out, context: renderer.context) } catch { check(false, "export", "\(error)") } }
        check(FileManager.default.fileExists(atPath: out.path), "exports")
    } catch { check(false, "opens", "\(error)") }
}

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) checks failed.")
exit(failures == 0 ? 0 : 1)
