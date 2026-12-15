import SwiftUI

/// Width-based responsive tier computed purely from the actual container width (never hardcoded by device model).
enum AdaptiveWidthTier: Equatable {
    case compact   // <= 375pt (e.g. iPhone SE / mini)
    case regular   // 376pt...402pt (standard / Pro)
    case large     // >= 403pt (Plus / Pro Max / landscape / iPad)

    static func from(width: CGFloat) -> AdaptiveWidthTier {
        if width <= 375 {
            return .compact
        } else if width <= 402 {
            return .regular
        } else {
            return .large
        }
    }
}

/// Centralized responsive spacing, sizing, and typography metrics for the Main App.
struct AdaptiveLayoutMetrics: Equatable {
    let tier: AdaptiveWidthTier
    let containerWidth: CGFloat

    init(width: CGFloat) {
        self.containerWidth = width
        self.tier = AdaptiveWidthTier.from(width: width)
    }

    /// Horizontal screen gutter.
    var horizontalPadding: CGFloat {
        switch tier {
        case .compact: return 12
        case .regular: return 16
        case .large: return 18
        }
    }

    /// Maximum readable content column width on wide/landscape/iPad screens.
    var maxContentWidth: CGFloat {
        560
    }

    /// Card internal horizontal padding.
    var cardHorizontalPadding: CGFloat {
        switch tier {
        case .compact: return 14
        case .regular: return 16
        case .large: return 18
        }
    }

    /// Card internal vertical padding (hero vs standard).
    func cardVerticalPadding(isHero: Bool) -> CGFloat {
        switch tier {
        case .compact: return isHero ? 14 : 11
        case .regular: return isHero ? 16 : 13
        case .large: return isHero ? 18 : 14
        }
    }

    /// Primary ETA digit font size in RouteCardView.
    func heroETAFontSize(isHero: Bool) -> CGFloat {
        switch tier {
        case .compact: return isHero ? 28 : 22
        case .regular: return isHero ? 30 : 23
        case .large: return isHero ? 32 : 24
        }
    }

    /// Top header circular orb diameter.
    var headerOrbSize: CGFloat {
        switch tier {
        case .compact: return 34
        case .regular: return 36
        case .large: return 38
        }
    }

    /// Spacing between stacked cards.
    var cardStackSpacing: CGFloat {
        tier == .compact ? 10 : 12
    }

    /// Pill horizontal padding.
    var pillHorizontalPadding: CGFloat {
        tier == .compact ? 10 : 12
    }
}

/// Lightweight proportional metrics for WidgetKit families computed from `GeometryReader.size`.
/// Strictly zero allocations / zero images to stay well below the 30MB WidgetKit memory cap.
struct AdaptiveWidgetMetrics {
    let size: CGSize

    var minSide: CGFloat { min(size.width, size.height) }
    var isCompactSmall: Bool { minSide <= 152 }
    var isCompactMedium: Bool { size.width <= 305 || size.height <= 148 }

    var smallHeroETAFontSize: CGFloat {
        if minSide <= 145 { return 24 }
        if minSide <= 158 { return 26 }
        return 29
    }

    var smallRowSpacing: CGFloat {
        isCompactSmall ? 3 : 5
    }

    var smallOrbSize: CGFloat {
        isCompactSmall ? 22 : 24
    }

    var mediumBadgeWidth: CGFloat {
        isCompactMedium ? 46 : 52
    }

    var mediumRowSpacing: CGFloat {
        isCompactMedium ? 4 : 6
    }

    var mediumHeaderSpacing: CGFloat {
        isCompactMedium ? 5 : 8
    }
}

// MARK: - SwiftUI Environment Key
private struct AdaptiveLayoutMetricsKey: EnvironmentKey {
    static let defaultValue = AdaptiveLayoutMetrics(width: 390)
}

extension EnvironmentValues {
    var adaptiveMetrics: AdaptiveLayoutMetrics {
        get { self[AdaptiveLayoutMetricsKey.self] }
        set { self[AdaptiveLayoutMetricsKey.self] = newValue }
    }
}

/// Constrains content to a centered readable column on wide/landscape/iPad screens
/// while keeping full-width edge-to-edge behavior on iPhone.
struct ReadableContentColumn: ViewModifier {
    @Environment(\.adaptiveMetrics) private var metrics

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: metrics.maxContentWidth)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    func readableContentColumn() -> some View {
        modifier(ReadableContentColumn())
    }
}
