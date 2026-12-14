import SwiftUI

enum ZoomLevel: Equatable {
    case fit
    /// Screen pixels per photo pixel; 1 is 100%.
    case scale(CGFloat)
    static let steps: [CGFloat] = [0.05, 0.1, 0.17, 0.25, 0.33, 0.5, 0.67, 1, 1.5, 2, 3, 4, 6, 8]
}

/// Which part of the photo is on screen and how large. Kept apart from the edits so that
/// zooming and panning redraw only the photo, not every control in the window.
@MainActor
final class Viewport: ObservableObject {
    @Published private(set) var zoom = ZoomLevel.fit
    @Published private(set) var center = CGPoint(x: 0.5, y: 0.5)
    /// Finished size in photo pixels.
    @Published var photoSize = CGSize.zero { didSet { if photoSize != oldValue { held = nil } } }
    @Published private(set) var size = CGSize.zero
    private(set) var pixelScale: CGFloat = 2
    /// Space kept free around the photo when it fits the window.
    var margin: CGFloat = Platform.isTouch ? 20 : 56
    /// The crop tool always shows the whole photo.
    var locked = false { didSet { if locked { stop(); zoom = .fit } } }
    /// Called after the view moved; `true` while the zoom is still changing.
    var changed: (Bool) -> Void = { _ in }
    private var animation: Task<Void, Never>?
    /// The spot on screen and the part of the photo it holds while one zoom is going on. Asking the
    /// view again at every step would drift, as the view stops at the edges of the photo.
    private var held: (spot: CGPoint, photo: CGPoint)?

    static let maximum: CGFloat = 8

    /// Screen pixels per photo pixel.
    var scale: CGFloat {
        if case .scale(let z) = zoom { return z }
        return fitScale
    }
    var fitScale: CGFloat {
        guard photoSize.width > 0, photoSize.height > 0 else { return 1 }
        return max(min((size.width - margin) * pixelScale / photoSize.width, (size.height - margin) * pixelScale / photoSize.height, 2), 0.01)
    }

    /// Where the whole photo sits in the canvas, in points. Larger than the canvas when zoomed in.
    var photoRect: CGRect {
        let z = scale / pixelScale
        let photo = CGSize(width: photoSize.width * z, height: photoSize.height * z)
        func origin(_ view: CGFloat, _ photo: CGFloat, _ c: CGFloat) -> CGFloat {
            let o = photo <= view ? (view - photo) / 2 : min(max(view / 2 - photo * c, view - photo), 0)
            return (o * pixelScale).rounded() / pixelScale // sit exactly on screen pixels
        }
        return CGRect(x: origin(size.width, photo.width, center.x), y: origin(size.height, photo.height, center.y),
                      width: photo.width, height: photo.height)
    }

    func setView(size s: CGSize, pixelScale p: CGFloat) {
        guard s != size || p != pixelScale else { return }
        pixelScale = p; size = s; held = nil
        center = kept(center)
        changed(false)
    }

    func reset() { stop(); held = nil; zoom = .fit; center = CGPoint(x: 0.5, y: 0.5) }

    // MARK: Zoom

    /// 0 is the whole photo, 1 the closest view. Each bit of travel multiplies the size by the same amount.
    var position: CGFloat {
        get { min(max(log(scale / fitScale) / log(Self.maximum / fitScale), 0), 1) }
        set {
            stop()
            var z = fitScale * pow(Self.maximum / fitScale, min(max(newValue, 0), 1))
            if abs(log2(z)) < 0.035 { z = 1 } // rest at exactly 100%
            apply(z, around: nil, live: true)
        }
    }

    /// Follows a pinch or scroll directly, holding still the spot under the pointer.
    func follow(to z: CGFloat, around spot: CGPoint?) { stop(); apply(z, around: spot, live: true) }

    /// Glides to a zoom level. Nil fits the whole photo.
    func glide(to target: CGFloat?, around spot: CGPoint? = nil) {
        guard !locked, photoSize.width > 0 else { return }
        stop(); held = nil
        let start = scale, end = min(max(target ?? fitScale, fitScale), Self.maximum)
        guard abs(log(end / start)) > 0.001 else { finish(target, spot); return }
        if Platform.reduceMotion() { finish(target, spot); return }
        let began = CACurrentMediaTime(), length = 0.24
        animation = Task { [weak self] in
            while let self, !Task.isCancelled {
                let t = min((CACurrentMediaTime() - began) / length, 1), eased = 1 - pow(1 - t, 3)
                if t >= 1 { self.finish(target, spot); return }
                self.apply(start * pow(end / start, eased), around: spot, live: true)
                try? await Task.sleep(nanoseconds: 7_000_000)
            }
        }
    }

    func step(_ direction: Int) {
        let z = scale
        if direction > 0 { if let next = ZoomLevel.steps.first(where: { $0 > z * 1.02 && $0 > fitScale }) { glide(to: next) } }
        else if let next = ZoomLevel.steps.last(where: { $0 < z * 0.98 }), next > fitScale { glide(to: next) } else { glide(to: nil) }
    }

    /// Switches between the whole photo and actual size at the spot clicked.
    func toggle(at spot: CGPoint? = nil) { glide(to: zoom == .fit ? max(1, fitScale * 1.5) : nil, around: spot) }

    private func finish(_ target: CGFloat?, _ spot: CGPoint?) { apply(target ?? fitScale, around: spot, live: false); held = nil }
    private func stop() { animation?.cancel(); animation = nil }

    private func apply(_ z: CGFloat, around spot: CGPoint?, live: Bool) {
        guard !locked, photoSize.width > 0, size.width > 0 else { return }
        let before = photoRect, a = spot ?? CGPoint(x: size.width / 2, y: size.height / 2)
        if held?.spot != a { held = (a, CGPoint(x: (a.x - before.minX) / before.width, y: (a.y - before.minY) / before.height)) }
        let f = held!.photo
        let next = min(z, Self.maximum)
        let level = next <= fitScale * 1.001 ? ZoomLevel.fit : .scale(next)
        if level != zoom { zoom = level }
        let k = scale / pixelScale, w = photoSize.width * k, h = photoSize.height * k
        center = kept(CGPoint(x: (size.width / 2 - a.x) / w + f.x, y: (size.height / 2 - a.y) / h + f.y))
        if level == .fit { held = nil }
        changed(live)
    }

    /// Two fingers: keeps one spot of the photo (0...1) under them while they spread and move.
    func hold(_ f: CGPoint, at a: CGPoint, scale z: CGFloat) {
        guard !locked, photoSize.width > 0, size.width > 0 else { return }
        stop(); held = nil
        let next = min(z, Self.maximum)
        zoom = next <= fitScale * 1.001 ? .fit : .scale(next)
        let k = scale / pixelScale
        center = kept(CGPoint(x: (size.width / 2 - a.x) / (photoSize.width * k) + f.x, y: (size.height / 2 - a.y) / (photoSize.height * k) + f.y))
        changed(true)
    }

    // MARK: Pan

    func pan(from start: CGPoint, by d: CGSize) {
        guard zoom != .fit else { return }
        stop(); held = nil
        let r = photoRect
        let next = kept(CGPoint(x: start.x - d.width / r.width, y: start.y - d.height / r.height))
        guard next != center else { return }
        center = next
        changed(false)
    }

    /// Keeps the view within the photo.
    private func kept(_ c: CGPoint) -> CGPoint {
        func keep(_ c: CGFloat, _ photo: CGFloat, _ view: CGFloat) -> CGFloat {
            guard photo > view, photo > 0 else { return 0.5 }
            let half = view / photo / 2
            return min(max(c, half), 1 - half)
        }
        let k = scale / pixelScale
        return CGPoint(x: keep(c.x, photoSize.width * k, size.width), y: keep(c.y, photoSize.height * k, size.height))
    }
}
