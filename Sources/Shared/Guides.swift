import PhotoCore
import SwiftUI

/// Lines laid over the photo to help compose it. They are never part of the exported file.
enum GridKind: String, CaseIterable, Identifiable {
    case off = "Off", thirds = "Thirds", golden = "Golden ratio", squares = "Squares", diagonals = "Diagonals", spiral = "Spiral", centre = "Center"
    var id: String { rawValue }

    func path(_ r: CGRect, columns: Int) -> Path {
        Path { p in
            func across(_ t: CGFloat) { p.move(to: CGPoint(x: r.minX, y: r.minY + t * r.height)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + t * r.height)) }
            func down(_ t: CGFloat) { p.move(to: CGPoint(x: r.minX + t * r.width, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + t * r.width, y: r.maxY)) }
            switch self {
            case .off: break
            case .thirds: for t in [1.0 / 3, 2.0 / 3] as [CGFloat] { across(t); down(t) }
            case .golden: for t in [0.381966, 0.618034] as [CGFloat] { across(t); down(t) }
            case .centre: across(0.5); down(0.5)
            case .squares:
                // True squares, counted along the longer side.
                let n = max(columns, 2), cell = max(r.width, r.height) / CGFloat(n)
                for i in 1..<n {
                    if CGFloat(i) * cell < r.width - 0.5 { down(CGFloat(i) * cell / r.width) }
                    if CGFloat(i) * cell < r.height - 0.5 { across(CGFloat(i) * cell / r.height) }
                }
            case .diagonals:
                let s = min(r.width, r.height)
                for (x, dx) in [(r.minX, s), (r.maxX, -s)] {
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x + dx, y: r.minY + s))
                    p.move(to: CGPoint(x: x, y: r.maxY)); p.addLine(to: CGPoint(x: x + dx, y: r.maxY - s))
                }
            case .spiral:
                // Quarter circles in ever smaller golden rectangles, stretched to fit the photo.
                let phi: CGFloat = 1.618034
                var box = CGRect(x: 0, y: 0, width: phi, height: 1), side = 0
                let fit = CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width / phi, y: r.height)
                for _ in 0..<9 {
                    let s = min(box.width, box.height)
                    var c = CGPoint.zero, from = 0.0
                    switch side {
                    case 0: c = CGPoint(x: box.minX + s, y: box.minY + s); from = 180; box = CGRect(x: box.minX + s, y: box.minY, width: box.width - s, height: box.height)
                    case 1: c = CGPoint(x: box.minX, y: box.minY + s); from = 270; box = CGRect(x: box.minX, y: box.minY + s, width: box.width, height: box.height - s)
                    case 2: c = CGPoint(x: box.maxX - s, y: box.minY); from = 0; box = CGRect(x: box.minX, y: box.minY, width: box.width - s, height: box.height)
                    default: c = CGPoint(x: box.maxX, y: box.maxY - s); from = 90; box = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height - s)
                    }
                    let middle = c, radius = s, start = from
                    p.addLines((0...16).map { (i: Int) -> CGPoint in
                        let a: CGFloat = CGFloat(start + Double(i) * 5.625) * .pi / 180
                        let q = CGPoint(x: middle.x + radius * CoreGraphics.cos(a), y: middle.y + radius * CoreGraphics.sin(a))
                        return q.applying(fit)
                    })
                    side = (side + 1) % 4
                }
            }
        }
    }
}

struct GridOverlay: View {
    let kind: GridKind, columns: Int, rect: CGRect
    var body: some View {
        let p = kind.path(rect, columns: columns)
        ZStack(alignment: .topLeading) { // dark under light, so lines show on any photo
            p.stroke(.black.opacity(0.28), lineWidth: 2)
            p.stroke(.white.opacity(0.85), lineWidth: 0.8)
        }
        .allowsHitTesting(false)
    }
}

enum RulerUnit: String, CaseIterable, Identifiable {
    case pixels = "px", inches = "in", centimetres = "cm", percent = "%"
    var id: String { rawValue }
    /// How many of these fit along `pixels` of the photo. Prints are measured at 300 dots per inch.
    func length(_ pixels: CGFloat) -> CGFloat {
        switch self { case .pixels: return pixels; case .inches: return pixels / 300; case .centimetres: return pixels / 300 * 2.54; case .percent: return 100 }
    }
}

/// Rulers along the top and left. Drag from one onto the photo to pull out a guide line.
struct Rulers: View {
    static let thickness: CGFloat = 20
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport
    @ObservedObject var pointer: Pointer
    let size: CGSize
    @AppStorage("rulerUnit") private var unit = RulerUnit.pixels
    @State private var pulled: UUID?

    var body: some View {
        let t = Self.thickness
        ZStack(alignment: .topLeading) {
            strip(vertical: false).frame(width: size.width, height: t)
            strip(vertical: true).frame(width: t, height: size.height)
            Button { unit = RulerUnit.allCases[(RulerUnit.allCases.firstIndex(of: unit)! + 1) % RulerUnit.allCases.count] } label: {
                Text(unit.rawValue).font(Theme.font(9, .medium)).foregroundStyle(Theme.accent).frame(width: t, height: t).background(Theme.background)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Change units. Inches and centimeters are for printing at 300 dots per inch.")
        }
        .uiCheck("rulers")
    }

    private func strip(vertical: Bool) -> some View {
        let r = viewport.photoRect, start = vertical ? r.minY : r.minX, extent = vertical ? r.height : r.width
        let total = unit.length(vertical ? viewport.photoSize.height : viewport.photoSize.width)
        return Canvas { ctx, s in
            ctx.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Theme.background))
            let perUnit = extent / max(total, 0.001), step = Self.step(58 / perUnit), length = vertical ? s.height : s.width
            let first = Int((-start / perUnit / step * 5).rounded(.down)), last = Int(((length - start) / perUnit / step * 5).rounded(.up))
            var ticks = Path()
            for i in first...max(first, last) {
                let at = start + CGFloat(i) / 5 * step * perUnit, whole = i % 5 == 0, long: CGFloat = whole ? 8 : 4
                if vertical { ticks.move(to: CGPoint(x: s.width - long, y: at)); ticks.addLine(to: CGPoint(x: s.width, y: at)) }
                else { ticks.move(to: CGPoint(x: at, y: s.height - long)); ticks.addLine(to: CGPoint(x: at, y: s.height)) }
                guard whole else { continue }
                let v = CGFloat(i / 5) * step
                let text = ctx.resolve(Text(v == v.rounded() ? String(Int(v)) : String(format: "%g", Double(v))).font(Theme.font(8.5)).foregroundStyle(Theme.muted))
                if vertical {
                    var c = ctx; c.translateBy(x: 7, y: at + 3); c.rotate(by: .degrees(-90)); c.draw(text, at: .zero, anchor: .trailing)
                } else { ctx.draw(text, at: CGPoint(x: at + 3, y: 7), anchor: .leading) }
            }
            ctx.stroke(ticks, with: .color(Theme.muted.opacity(0.7)), lineWidth: 0.75)
            if let p = pointer.at {
                let at = vertical ? p.y : p.x
                ctx.fill(Path(vertical ? CGRect(x: 0, y: at - 0.5, width: s.width, height: 1) : CGRect(x: at - 0.5, y: 0, width: 1, height: s.height)), with: .color(Theme.accent))
            }
        }
        .overlay(alignment: vertical ? .trailing : .bottom) { Theme.line.frame(width: vertical ? 1 : nil, height: vertical ? nil : 1) }
        .contentShape(Rectangle())
        .highPriorityGesture(DragGesture(minimumDistance: 2)
            .onChanged { g in
                // The top ruler gives lines across, the left one lines down.
                let at = vertical ? (g.location.x - r.minX) / r.width : (g.location.y - r.minY) / r.height
                if pulled == nil { let new = Guide(vertical: vertical, at: at); pulled = new.id; model.guides.append(new) }
                if let i = model.guides.firstIndex(where: { $0.id == pulled }) { model.guides[i].at = at }
            }
            .onEnded { _ in
                if let g = model.guides.first(where: { $0.id == pulled }), !(0...1).contains(g.at) { model.guides.removeAll { $0.id == g.id } }
                pulled = nil
            })
        .help("Drag onto the photo to add a guide line. Drag it back to remove it.")
    }

    /// The next of 1, 2 or 5 times a power of ten.
    private static func step(_ v: CGFloat) -> CGFloat {
        let p = pow(10, floor(log10(max(v, 1e-6))))
        return ([1, 2, 5, 10].first { $0 * p >= v } ?? 10) * p
    }
}

struct GuideLines: View {
    @EnvironmentObject var model: EditorModel
    @EnvironmentObject var viewport: Viewport
    var body: some View {
        let r = viewport.photoRect, s = viewport.size
        let p = Path { p in
            for g in model.guides {
                if g.vertical { let x = r.minX + g.at * r.width; p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: s.height)) }
                else { let y = r.minY + g.at * r.height; p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: s.width, y: y)) }
            }
        }
        ZStack(alignment: .topLeading) {
            p.stroke(.white.opacity(0.6), lineWidth: 2.5)
            p.stroke(Theme.fill, lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

/// The choices behind the grid button.
struct GuideOptions: View {
    @EnvironmentObject var model: EditorModel
    @AppStorage("grid") private var grid = GridKind.off
    @AppStorage("gridColumns") private var columns = 8.0
    @AppStorage("rulers") private var rulers = false
    @AppStorage("rulerUnit") private var unit = RulerUnit.pixels

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Grid").font(Theme.font(13, .semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(GridKind.allCases) { k in
                    Tile(name: k.rawValue, selected: grid == k) { grid = k } icon: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 2).stroke(lineWidth: 1)
                            k.path(CGRect(x: 0, y: 0, width: 28, height: 18), columns: 5).stroke(lineWidth: 0.7)
                        }
                        .frame(width: 28, height: 18)
                    }
                }
            }
            if grid == .squares { AdjustSlider(name: "Squares along the long side", value: $columns, range: 2...32, neutral: 8) }
            Theme.line.frame(height: 1)
            Toggle("Show rulers", isOn: $rulers).toggleStyle(CheckStyle())
            if rulers {
                Choices(options: RulerUnit.allCases.map { ($0.rawValue, $0) }, selection: $unit)
                HStack {
                    Text("Drag from a ruler to add a guide line.").font(Theme.font(11.5)).foregroundStyle(Theme.muted)
                    Spacer()
                    if !model.guides.isEmpty { Button("Clear lines") { model.guides = [] }.buttonStyle(QuietButton()) }
                }
            }
        }
        .padding(18).frame(width: Platform.isTouch ? nil : 330).background(Theme.background).foregroundStyle(Theme.ink)
    }
}
