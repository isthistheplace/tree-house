import AppKit
import SwiftUI

// Draws the app icon from the TreeMark logo. Used by build.sh.
// Usage: make-icon folder.iconset
@main struct MakeIcon {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
            let n = points * scale, s = CGFloat(n)
            let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: s); ctx.scaleBy(x: 1, y: -1)
            let tile = CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.025, color: CGColor(gray: 0, alpha: 0.28))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.addPath(CGPath(roundedRect: tile, cornerWidth: s * 0.18, cornerHeight: s * 0.18, transform: nil)); ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(CGColor(srgbRed: 0.247, green: 0.42, blue: 0.294, alpha: 1))
            ctx.setLineWidth(max(s * 0.02, n <= 32 ? 1.2 : 0)); ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.addPath(TreeMark().path(in: tile.insetBy(dx: s * 0.08, dy: s * 0.08)).cgPath); ctx.strokePath()
            let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
        }
    }
}
