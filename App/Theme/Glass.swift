import SwiftUI

enum LiquidGlass {
    static var isAvailable: Bool {
        if #available(macOS 26, *) { true } else { false }
    }

    /// UI tests render glass opaque, as with Reduce Transparency, so the contrast audit does not depend on
    /// whatever shows through it: the desktop or the content scrolling under a bar (#244).
    static let isOpaqueForTests: Bool = {
        #if DEBUG
        // Read directly: RutawaveTests compiles this file without RutawaveApp.swift, where UITestFixtures lives.
        ProcessInfo.processInfo.arguments.contains("-UITestFixtures")
        #else
        false
        #endif
    }()
}

private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let fallback: Color?
    let interactive: Bool
    @Environment(\.themeBase) private var themeBase
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var reduceTransparency: Bool { systemReduceTransparency || LiquidGlass.isOpaqueForTests }

    func body(content: Content) -> some View {
        if #available(macOS 26, *), !reduceTransparency {
            // Glass alone lets bright artwork wash out the controls on it.
            content
                .background(themeBase.opacity(Metrics.glassBackingOpacity), in: shape)
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else if let fallback {
            content.background(fallback, in: shape).background(themeBase, in: shape)
        } else if reduceTransparency {
            content.background(themeBase, in: shape)
        } else {
            content
        }
    }
}

private struct WindowBackdrop: ViewModifier {
    @Environment(\.themeBase) private var themeBase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isOpaque: Bool { reduceTransparency || LiquidGlass.isOpaqueForTests }

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.containerBackground(for: .window) {
                if isOpaque {
                    themeBase
                } else {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        themeBase.opacity(0.55)
                    }
                }
            }
        } else {
            content.background(themeBase)
        }
    }
}

private struct PopoverSurface: ViewModifier {
    @Environment(\.themeBase) private var themeBase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if LiquidGlass.isAvailable && !reduceTransparency { content } else { content.background(themeBase) }
    }
}

extension View {
    /// Liquid Glass on macOS 26 and later; before it, `fallback` over the theme base, or nothing when `fallback` is nil. The opaque theme base when Reduce Transparency is on.
    func glassSurface(in shape: some Shape, fallback: Color? = .surfaceRaised, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, fallback: fallback, interactive: interactive))
    }

    /// Lets neighbouring glass shapes blend; a no-op before macOS 26.
    @ViewBuilder
    func glassGroup() -> some View {
        if #available(macOS 26, *) {
            GlassEffectContainer { self }
        } else {
            self
        }
    }

    /// Translucent window: the desktop shows through a material tinted with the theme base. Opaque before macOS 15, and the opaque theme base when Reduce Transparency is on.
    func windowBackdrop() -> some View { modifier(WindowBackdrop()) }

    /// System popovers are Liquid Glass on macOS 26; an opaque fill there would hide it. The opaque theme base when Reduce Transparency is on.
    func popoverSurface() -> some View { modifier(PopoverSurface()) }
}
