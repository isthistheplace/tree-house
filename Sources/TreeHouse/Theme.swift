import AppKit
import SwiftUI

/// Colors and shared controls: white, green accents, serif type.
enum Theme {
    static let background = Color.white
    static let ink = Color(red: 0.12, green: 0.165, blue: 0.135)
    static let muted = Color(red: 0.37, green: 0.425, blue: 0.385)
    static let accent = Color(red: 0.247, green: 0.42, blue: 0.294)
    static let wash = Color(red: 0.93, green: 0.955, blue: 0.934) // hover and selection
    static let line = Color(red: 0.885, green: 0.91, blue: 0.888)
    /// Times New Roman comes with macOS. It runs small, so sizes are scaled up a little.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(weight == .regular ? "TimesNewRomanPSMT" : "TimesNewRomanPS-BoldMT", fixedSize: (size * 1.14).rounded())
    }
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
                .font(Theme.font(13))
                .foregroundStyle(selected ? Theme.accent : Theme.ink)
                .padding(.horizontal, 9).frame(minWidth: 30, minHeight: 28)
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
            .padding(.horizontal, 14).frame(minHeight: 30)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.35)
    }
}

struct CheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(configuration.isOn ? Theme.accent : .white)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(configuration.isOn ? Theme.accent : Theme.muted.opacity(0.6)) }
                    .overlay { if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }
                    .frame(width: 16, height: 16)
                configuration.label.font(Theme.font(13)).foregroundStyle(Theme.ink)
            }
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
                    Text(name).font(Theme.font(12, selection == value ? .medium : .regular))
                        .foregroundStyle(selection == value ? Theme.accent : Theme.muted)
                        .lineLimit(1).frame(maxWidth: .infinity, minHeight: 24)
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
            HStack { Text(title).lineLimit(1); Spacer(minLength: 6); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(QuietButton(outlined: true))
    }
}
