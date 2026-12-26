import AppKit
import SwiftUI

/// Hover and press feedback shared by the app's button styles: a click always shows it landed (#226).
private struct Feedback<Content: View>: View {
    let isPressed: Bool
    @ViewBuilder let content: (_ isHovering: Bool) -> Content
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        content(isEnabled && isHovering)
            .opacity(isEnabled ? (isPressed ? Metrics.pressedOpacity : 1) : Metrics.unavailableOpacity)
            .scaleEffect(isEnabled && isPressed && !reduceMotion ? Metrics.pressedScale : 1)
            .animation(Motion.animation(Motion.hover, reduceMotion: reduceMotion), value: isHovering)
            .onHover { isHovering = $0 }
    }
}

struct PillButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        Feedback(isPressed: configuration.isPressed) { isHovering in
            configuration.label
                .font(.rwButton)
                .foregroundStyle(isProminent ? .textOnInverse : .textPrimary)
                .padding(.horizontal, Metrics.space16)
                .frame(height: Metrics.pillHeight)
                .background(isProminent ? .surfaceInverse : .surfaceFill, in: Capsule())
                .overlay { Capsule().fill(isProminent ? Color.black : .white).opacity(isHovering ? Metrics.hoverTint : 0) }
                .fixedSize()
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    enum Hover {
        /// Lifts a label that brings its own fill: chips, round buttons, artwork.
        case lift
        /// A round fill behind a bare glyph.
        case circle
        /// A row fill, for list rows and menu rows in popovers.
        case highlight
        /// For rows that draw their own hover background.
        case none
    }

    var hover: Hover = .lift

    func makeBody(configuration: Configuration) -> some View {
        Feedback(isPressed: configuration.isPressed) { isHovering in
            switch hover {
            case .lift:
                configuration.label.brightness(isHovering ? Metrics.hoverTint : 0)
            case .circle:
                configuration.label.background(isHovering ? Color.surfaceFill : .clear, in: Circle())
            case .highlight:
                configuration.label.background(
                    isHovering ? Color.surfaceFill : .clear, in: RoundedRectangle(cornerRadius: Metrics.radiusThumb))
            case .none:
                configuration.label
            }
        }
    }
}

/// A text link: underlined with the link pointer on hover. Accent colour unless the label sets its own.
struct LinkButtonStyle: ButtonStyle {
    var isAccent = true

    func makeBody(configuration: Configuration) -> some View {
        Feedback(isPressed: configuration.isPressed) { isHovering in
            if isAccent {
                configuration.label.foregroundStyle(.accentLink).underline(isHovering)
            } else {
                configuration.label.underline(isHovering)
            }
        }
        .modifier(LinkPointer())
    }
}

/// The pointing hand is for links, cards, tiles and clickable artwork; native controls keep the arrow (HIG, Pointing devices).
struct LinkPointer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.pointerStyle(.link)
        } else {
            content.modifier(LegacyLinkPointer())
        }
    }
}

/// Keeps the arrow over controls laid on top of a card's hand-pointer artwork.
struct ArrowPointer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.pointerStyle(.default)
        } else {
            // macOS 14: NSCursor.pop() cannot pop a specific push, so an arrow push could leave the hand stuck.
            content
        }
    }
}

private struct LegacyLinkPointer: ViewModifier {
    @State private var isPushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                guard inside != isPushed else { return }
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                isPushed = inside
            }
            // A view removed under the pointer gets no exit event; without this the hand stays.
            .onDisappear {
                if isPushed { NSCursor.pop() }
                isPushed = false
            }
    }
}

struct BarIconButton: View {
    let symbol: String
    let size: CGFloat
    let label: LocalizedStringKey
    var isOn = false
    var activeTint: Color = .textPrimary
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var showsCircleGlyph: Bool { isOn && differentiateWithoutColor }

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: symbol)
                .labelStyle(.iconOnly)
                .symbolVariant(showsCircleGlyph ? .circle.fill : (isOn ? .fill : .none))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .font(.rwIcon(size))
                .foregroundStyle(isOn ? activeTint : .textPrimary)
                .frame(width: max(size, Metrics.hitTarget), height: max(size, Metrics.hitTarget))
                .background(isOn && !showsCircleGlyph ? .surfaceFill : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle(hover: .circle))
        .help(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
