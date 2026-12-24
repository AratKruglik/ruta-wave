import SwiftUI

extension Color {
    fileprivate static func asset(_ name: String) -> Color {
        Color(name, bundle: .main)
    }

    /// A colour from a response: 0xAARRGGBB.
    init(argb: UInt32) {
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255,
            opacity: Double(argb >> 24) / 255)
    }
}

extension ShapeStyle where Self == Color {
    static var themeBase: Color { .asset("RWThemeBase") }
    static var surfaceFill: Color { .asset("RWSurfaceFill") }
    static var surfaceRaised: Color { .asset("RWSurfaceRaised") }
    static var surfaceField: Color { .asset("RWSurfaceField") }
    static var surfaceInverse: Color { .asset("RWSurfaceInverse") }
    static var textPrimary: Color { .asset("RWTextPrimary") }
    static var textSecondary: Color { .asset("RWTextSecondary") }
    static var textTertiary: Color { .asset("RWTextTertiary") }
    static var textOnInverse: Color { .asset("RWTextOnInverse") }
    static var textDisabled: Color { .asset("RWTextDisabled") }
    static var accentProgress: Color { .asset("AccentColor") }
    static var accentLink: Color { .asset("RWAccentLink") }
    static var strokeSubtle: Color { .asset("RWStrokeSubtle") }
    static var strokeFocus: Color { .asset("RWStrokeFocus") }
    static var scrim: Color { Color.black.opacity(0.60) }
    static var shadow: Color { Color.black.opacity(0.25) }
}

extension Font {
    // shortcut: the display, shelf-title and icon sizes are deliberately larger than any macOS text style, so they stay fixed; upgrade if the app gets an in-app text-size setting.
    static let rwDisplay = Font.system(size: 40, weight: .bold)
    static let rwShelfTitle = Font.system(size: 24, weight: .bold)
    static let rwShelfStrapline = Font.callout
    static let rwTab = Font.body.weight(.medium)
    static let rwNav = Font.title3
    static let rwBody = Font.body
    static let rwTitle = Font.body.weight(.medium)
    static let rwCaption = Font.callout
    static let rwButton = Font.body.weight(.medium)

    static func rwIcon(_ size: CGFloat) -> Font { .system(size: size) }
}

enum Metrics {
    static let unavailableOpacity = 0.4
    static let pressedOpacity = 0.7
    static let pausedGlyphOpacity = 0.7
    static let pressedScale = 0.97
    /// How much a hovered fill lightens (or a prominent one darkens).
    static let hoverTint = 0.08
    static let space4: CGFloat = 4
    static let space8: CGFloat = 8
    static let space12: CGFloat = 12
    static let space16: CGFloat = 16
    static let space24: CGFloat = 24
    static let space32: CGFloat = 32
    static let space48: CGFloat = 48

    static let topBarHeight: CGFloat = 64
    static let contentMaxWidth: CGFloat = 1200
    static let radiusBar: CGFloat = 20
    static let trafficLightsInset: CGFloat = 76
    static let playerBarHeight: CGFloat = 64
    static let progressHeight: CGFloat = 3
    static let progressHoverHeight: CGFloat = 5
    static let sidebarWidth: CGFloat = 240
    static let sidebarAutoCollapseWidth: CGFloat = 1100
    static let minWindowWidth: CGFloat = 720
    static let minWindowHeight: CGFloat = 600
    static let defaultWindowWidth: CGFloat = 1280
    static let defaultWindowHeight: CGFloat = 800
    static let contentBottomMargin: CGFloat = 48

    static let radiusThumb: CGFloat = 4
    static let radiusCard: CGFloat = 8
    static let radiusTile: CGFloat = 12
    static let radiusCover: CGFloat = 12

    static let iconPin: CGFloat = 10
    static let iconTrend: CGFloat = 12
    static let sidebarThumb: CGFloat = 32
    static let glassBackingOpacity: Double = 0.7
    static let iconRow: CGFloat = 16
    static let iconBar: CGFloat = 20
    static let iconSidebar: CGFloat = 24
    static let iconTransport: CGFloat = 28
    static let iconPlay: CGFloat = 36
    static let hitTarget: CGFloat = 32
    static let pillHeight: CGFloat = 32
    static let artworkSize: CGFloat = 40
    static let videoArtworkWidth: CGFloat = 71
    static let avatarSize: CGFloat = 32
    static let miniPlayerWidth: CGFloat = 320
    static let miniPlayerArtworkSize: CGFloat = 64
    static let playerBarCenterMaxWidth: CGFloat = 560

    static let chipHeight: CGFloat = 36
    static let shelfControl: CGFloat = 36
    static let cardSize: CGFloat = 180
    static let videoCardHeight: CGFloat = 180
    static let cardPlayButton: CGFloat = 40
    static let tileHeight: CGFloat = 108
    static let rowThumb: CGFloat = 48
    static let rowThumbCompact: CGFloat = 32
    static let rowHeightCompact: CGFloat = 56
    static let rowHeightDetailed: CGFloat = 64
    static let rowHeightNumbered: CGFloat = 48
    static let explicitBadge: CGFloat = 14
    static let quickPickRows = 4
    static let rowColumnWidth: CGFloat = 440
    static let artistColumnWidth: CGFloat = 280
    static let widePageWidth: CGFloat = 1100
    static let headerRowWidth: CGFloat = 640
    static let entityCoverCompact: CGFloat = 160
    static let playerArtworkMax: CGFloat = 560
    static let playerPanelMinWidth: CGFloat = 360
    static let playerPanelMaxWidth: CGFloat = 420
    static let searchFieldHeight: CGFloat = 42
    static let searchFieldHeightCompact: CGFloat = 32
    static let searchRowHeight: CGFloat = 48
    static let searchEntityRowHeight: CGFloat = 56
    static let entityCover: CGFloat = 240
    static let artistHeroHeight: CGFloat = 360
    static let actionButton: CGFloat = 40
    static let playButton: CGFloat = 64
    static let searchSectionRows = 4
    static let dropdownShadowRadius: CGFloat = 16
    static let dropIndicator: CGFloat = 2
    static let dropIndicatorCap: CGFloat = 6
}

enum Motion {
    static let hover = 0.12
    static let panel = 0.2
    static let page = 0.5
    /// The page spring still creeps after its nominal duration.
    static let pageSettled = 0.8
    /// The system push animation, measured from the new page's first body.
    static let push = 0.5
    static let toastDuration: Duration = .seconds(3)
    static let toastActionDuration: Duration = .seconds(6)

    static func animation(_ duration: Double, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .snappy(duration: duration)
    }

    static func pageAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: page)
    }
}

extension EnvironmentValues {
    /// The window's base colour: neutral, or tinted by the playing artwork. Previews fall back to the neutral token.
    @Entry var themeBase: Color = .themeBase
    /// The page's own width, rounded down to a layout step and seeded by the shell so the first frame already fits.
    @Entry var pageWidth = Metrics.defaultWindowWidth
    /// When a pushed page stops moving. Section roots appear in place and have none.
    @Entry var pushEnd: ContinuousClock.Instant?
    /// The pushed page's own route; section roots have none.
    @Entry var pageRoute: Route?
}
