import SwiftUI
import UIKit

// What the shared controls need on iPhone.

/// A panel's name in the row above the settings, with a dot when something in it was changed.
struct PanelName: Equatable, Sendable { let title: String, changed: Bool }

/// Every panel reports its name, so the row always matches what the tool offers.
struct PanelNames: PreferenceKey {
    static let defaultValue: [PanelName] = []
    static func reduce(value: inout [PanelName], nextValue: () -> [PanelName]) { value += nextValue() }
}

private struct ShownPanelKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// Title of the one panel to show.
    var shownPanel: String? {
        get { self[ShownPanelKey.self] }
        set { self[ShownPanelKey.self] = newValue }
    }
}

/// Turns sideways drags into slider movement and leaves up and down to the scrolling list around it.
/// Distances and places are given as a part of the width.
struct SlidePad: UIViewRepresentable {
    let began: () -> Void
    let moved: (CGFloat) -> Void
    let tapped: (CGFloat) -> Void
    let doubleTapped: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), c = context.coordinator
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.double))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: c, action: #selector(Coordinator.single))
        single.require(toFail: double)
        [pan, double, single].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.pad = self }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pad: SlidePad
        init(_ pad: SlidePad) { self.pad = pad }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            if g.state == .began { pad.began() }
            // The knob stays inside the line, so it travels a little less than the full width.
            if g.state == .began || g.state == .changed { pad.moved(g.translation(in: view).x / max(view.bounds.width - TrackLine.knob, 1)) }
        }
        @objc func single(_ g: UITapGestureRecognizer) {
            if let view = g.view { pad.tapped(g.location(in: view).x / max(view.bounds.width, 1)) }
        }
        @objc func double(_ g: UITapGestureRecognizer) { pad.doubleTapped() }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
        /// Scrolling waits until it is clear that the drag is not sideways.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            g is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
