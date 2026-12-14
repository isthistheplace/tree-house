import SwiftUI

/// Colors and shared controls: green accents on white, or on near-black in Dark Mode.
/// Every color follows the system's appearance by itself.
enum Theme {
    /// Panels and windows.
    static let background = color((1, 1, 1), (0.112, 0.124, 0.116))
    /// Behind the photo: close to neutral, so it does not sway how colors look.
    static let canvas = color((0.953, 0.960, 0.954), (0.070, 0.076, 0.072))
    static let ink = color((0.12, 0.165, 0.135), (0.905, 0.928, 0.910))
    static let muted = color((0.37, 0.425, 0.385), (0.620, 0.668, 0.634))
    static let accent = color((0.247, 0.42, 0.294), (0.545, 0.765, 0.600))
    /// Filled buttons, with white text on top.
    static let fill = color((0.247, 0.42, 0.294), (0.285, 0.470, 0.338))
    static let wash = color((0.93, 0.955, 0.934), (0.172, 0.208, 0.184)) // hover and selection
    static let line = color((0.885, 0.91, 0.888), (0.200, 0.222, 0.208))
    static let track = color((0.855, 0.885, 0.860), (0.262, 0.290, 0.272))
    static let knob = color((1, 1, 1), (0.850, 0.885, 0.860))

    private static func color(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { look in
            let c = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { look in
            let c = look.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #endif
    }

    /// The system's own typeface, SF Pro.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size * Platform.type, weight: weight) }
}

/// Quiet button: plain until the pointer is over it.
struct QuietButton: ButtonStyle {
    var selected = false
    var outlined = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, selected: selected, outlined: outlined) }

    private struct Face: View {
        let configuration: Configuration
        let selected: Bool, outlined: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        var body: some View {
            configuration.label
                .font(Theme.font(12.5))
                .foregroundStyle(selected ? Theme.accent : Theme.ink)
                .padding(.horizontal, 9).frame(minWidth: Platform.isTouch ? 42 : 30, minHeight: Platform.isTouch ? 40 : 28)
                .background(selected || configuration.isPressed || (hover && enabled) ? Theme.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay { if outlined { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line) } }
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// The one filled button in each place.
struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Theme.font(13, .medium)).foregroundStyle(.white)
            .padding(.horizontal, 14).frame(minHeight: Platform.isTouch ? 38 : 30)
            .background(Theme.fill.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.35)
    }
}

struct CheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(configuration.isOn ? Theme.fill : Theme.background)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(configuration.isOn ? Theme.accent : Theme.muted.opacity(0.6)) }
                    .overlay { if configuration.isOn { Image(systemName: "checkmark").font(Theme.font(9, .bold)).foregroundStyle(.white) } }
                    .frame(width: 16 * Platform.type, height: 16 * Platform.type)
                configuration.label.font(Theme.font(12.5)).foregroundStyle(Theme.ink)
            }
            .frame(minHeight: Platform.isTouch ? 34 : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// A row of choices with one selected.
struct Choices<T: Hashable>: View {
    let options: [(String, T)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.1) { name, value in
                Button { selection = value } label: {
                    Text(name).font(Theme.font(11.5, selection == value ? .medium : .regular))
                        .foregroundStyle(selection == value ? Theme.accent : Theme.muted)
                        .lineLimit(1).frame(maxWidth: .infinity, minHeight: Platform.isTouch ? 36 : 24)
                        .background(selection == value ? Theme.wash : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
    }
}

/// A dropdown that keeps the app's type.
struct DropDown<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        Menu { content } label: {
            HStack { Text(title).lineLimit(1); Spacer(minLength: 6); Image(systemName: "chevron.down").font(Theme.font(9, .semibold)) }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(QuietButton(outlined: true))
    }
}

/// A square choice with a picture and a name, for adding masks and blurs or choosing a shape.
struct Tile<Icon: View>: View {
    let name: String
    var selected = false
    let action: () -> Void
    @ViewBuilder var icon: Icon
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                icon.frame(height: 20 * Platform.type)
                Text(name).font(Theme.font(10.5, selected ? .medium : .regular)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
            }
            .foregroundStyle(selected ? Theme.accent : Theme.ink)
            .padding(.horizontal, 3).frame(maxWidth: .infinity, minHeight: 60)
            .background(selected || hover ? Theme.wash : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Theme.accent : Theme.line) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct IconButton: View {
    let icon: String, help: String
    var selected = false
    let action: () -> Void
    init(_ icon: String, _ help: String, selected: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.help = help; self.selected = selected; self.action = action
    }
    var body: some View {
        Button(action: action) { Image(systemName: icon).font(Theme.font(Platform.isTouch ? 14 : 12.5)) }
            .buttonStyle(QuietButton(selected: selected)).help(help)
            .accessibilityLabel(Platform.isTouch ? String(help.prefix { $0 != "(" }) : help) // keys mean nothing on a phone
    }
}
