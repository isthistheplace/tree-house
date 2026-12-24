import AppKit
let w = 1800, h = 1200, c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: 1)!
let g = CGGradient(colorsSpace: nil, colors: [CGColor(red: 0.9, green: 0.6, blue: 0.4, alpha: 1), CGColor(red: 0.25, green: 0.45, blue: 0.75, alpha: 1)] as CFArray, locations: nil)!
c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
c.setFillColor(CGColor(red: 0.2, green: 0.35, blue: 0.2, alpha: 1)); c.fillEllipse(in: CGRect(x: -200, y: -500, width: 1400, height: 900)); c.fillEllipse(in: CGRect(x: 800, y: -600, width: 1500, height: 900))
c.setFillColor(CGColor(red: 1, green: 0.95, blue: 0.8, alpha: 1)); c.fillEllipse(in: CGRect(x: 1200, y: 800, width: 180, height: 180))
try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
