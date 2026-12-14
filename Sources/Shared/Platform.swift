import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
typealias Clipboard = NSPasteboard
#else
import UIKit
typealias PlatformImage = UIImage
typealias Clipboard = UIPasteboard
#endif

/// The few sizes and words that differ between a pointer and a finger.
enum Platform {
    #if os(macOS)
    static let isTouch = false
    /// Multiplies type sizes.
    static let type: CGFloat = 1
    /// Multiplies how close a drag must start to grab something on the photo.
    static let reach: CGFloat = 1
    static let click = "Click"
    static let reduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    #else
    static let isTouch = true
    static let type: CGFloat = 1.2
    static let reach: CGFloat = 2.1
    static let click = "Tap"
    static let reduceMotion = { UIAccessibility.isReduceMotionEnabled }
    #endif
}

extension Clipboard {
    private static let edits = "local.treehouse.edits"
    #if os(macOS)
    var holdsEdits: Bool { availableType(from: [.init(Self.edits)]) != nil }
    var editsData: Data? {
        get { data(forType: .init(Self.edits)) }
        set { clearContents(); if let newValue { setData(newValue, forType: .init(Self.edits)) } }
    }
    #else
    var holdsEdits: Bool { contains(pasteboardTypes: [Self.edits]) }
    var editsData: Data? {
        get { data(forPasteboardType: Self.edits) }
        set { if let newValue { setData(newValue, forPasteboardType: Self.edits) } else { items = [] } }
    }
    #endif
}

#if os(iOS)
extension View {
    /// Marks controls for the Mac app's own checks; nothing to do here.
    func uiCheck(_ name: String) -> some View { self }
}
#endif
