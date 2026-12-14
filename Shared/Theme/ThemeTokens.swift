import SwiftUI

enum AppThemePreference: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟隨系統"
        case .light: return "晴空粉彩"
        case .dark: return "純粹石墨"
        }
    }

    var shortLabel: String {
        switch self {
        case .system: return "系統"
        case .light: return "日間"
        case .dark: return "夜間"
        }
    }
}

struct ThemeTokens {
    let isDark: Bool

    // MARK: - Surfaces
    let canvas: Color
    let recessedSurface: Color
    let cardSurface: Color
    let elevatedSurface: Color
    let controlSurface: Color
    let controlPressed: Color

    // MARK: - Borders
    let border: Color
    let borderStrong: Color

    // MARK: - Text Hierarchy
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color

    // MARK: - Accents & Primary Button
    let accentSky: Color
    let accentSkyLight: Color
    let accentSkyDeep: Color
    let accentSkySoft: Color

    let accentSakura: Color
    let accentSakuraDeep: Color
    let accentSakuraSoft: Color

    let primaryButtonText: Color
    let primaryButtonBorder: Color

    // MARK: - Semantic Status
    let statusCatchable: Color
    let statusWarning: Color
    let statusMissed: Color

    // MARK: - HK Bus Operator Semantic Palette
    let kmbText: Color
    let kmbBg: Color
    let kmbBorder: Color
    let kmbStripe: Color

    let ctbText: Color
    let ctbBg: Color
    let ctbBorder: Color
    let ctbStripe: Color

    // MARK: - Shadows
    let shadowColor: Color
    let shadowRadius: CGFloat
    let shadowY: CGFloat

    // MARK: - Radii
    static let cardRadius: CGFloat = 24
    static let sheetRadius: CGFloat = 24
    static let controlRadius: CGFloat = 14
    static let inputRadius: CGFloat = 12

    // MARK: - Presets
    static let skyCloudPastel = ThemeTokens(
        isDark: false,
        canvas: Color(hex: 0xFAFCFF),
        recessedSurface: Color(hex: 0xF2F7FD),
        cardSurface: Color(hex: 0xFFFFFF),
        elevatedSurface: Color(hex: 0xFFFFFF),
        controlSurface: Color(hex: 0xF2F7FD),
        controlPressed: Color(hex: 0xE0F2FE),
        border: Color(hex: 0xE6F0FA),
        borderStrong: Color(hex: 0xC6E0FA),
        textPrimary: Color(hex: 0x3B4B64),
        textSecondary: Color(hex: 0x5E6F87),
        textMuted: Color(hex: 0x8A99B2),
        accentSky: Color(hex: 0x7CC6FE),
        accentSkyLight: Color(hex: 0xA6DAFF),
        accentSkyDeep: Color(hex: 0x5BB3F5),
        accentSkySoft: Color(hex: 0xE0F2FE),
        accentSakura: Color(hex: 0xFFAEC9),
        accentSakuraDeep: Color(hex: 0xE56A95),
        accentSakuraSoft: Color(hex: 0xFFEBF2),
        primaryButtonText: Color(hex: 0x2B425E),
        primaryButtonBorder: Color(hex: 0x5BB3F5),
        statusCatchable: Color(hex: 0x16A34A),
        statusWarning: Color(hex: 0xD97706),
        statusMissed: Color(hex: 0xD93B4E),
        kmbText: Color(hex: 0xD93B4E),
        kmbBg: Color(hex: 0xFFEBEF),
        kmbBorder: Color(hex: 0xFBCFD6),
        kmbStripe: Color(hex: 0xE5485B),
        ctbText: Color(hex: 0x9A6B00),
        ctbBg: Color(hex: 0xFFF5CC),
        ctbBorder: Color(hex: 0xF7E18B),
        ctbStripe: Color(hex: 0xF2BE22),
        shadowColor: Color(hex: 0x7CC6FE, alpha: 0.22),
        shadowRadius: 18,
        shadowY: 8
    )

    static let pureNeutralGraphite = ThemeTokens(
        isDark: true,
        canvas: Color(hex: 0x151619),
        recessedSurface: Color(hex: 0x18191E),
        cardSurface: Color(hex: 0x1E2025),
        elevatedSurface: Color(hex: 0x25272E),
        controlSurface: Color(hex: 0x23252C),
        controlPressed: Color(hex: 0x2C2F38),
        border: Color.white.opacity(0.07),
        borderStrong: Color.white.opacity(0.14),
        textPrimary: Color(hex: 0xF2F3F5),
        textSecondary: Color(hex: 0x9A9EA9),
        textMuted: Color(hex: 0x6E727D),
        accentSky: Color(hex: 0xD8DBE2),
        accentSkyLight: Color(hex: 0xF2F3F5),
        accentSkyDeep: Color(hex: 0x9A9EA9),
        accentSkySoft: Color(hex: 0x25272E),
        accentSakura: Color(hex: 0x9A9EA9),
        accentSakuraDeep: Color(hex: 0xD8DBE2),
        accentSakuraSoft: Color(hex: 0x23252C),
        primaryButtonText: Color(hex: 0x151619),
        primaryButtonBorder: Color.white.opacity(0.16),
        statusCatchable: Color(hex: 0x4ADE80),
        statusWarning: Color(hex: 0xFBBF24),
        statusMissed: Color(hex: 0xF06A6E),
        kmbText: Color(hex: 0xF06A6E),
        kmbBg: Color(hex: 0xF06A6E, alpha: 0.16),
        kmbBorder: Color(hex: 0xF06A6E, alpha: 0.28),
        kmbStripe: Color(hex: 0xF06A6E),
        ctbText: Color(hex: 0xEAB938),
        ctbBg: Color(hex: 0xEAB938, alpha: 0.16),
        ctbBorder: Color(hex: 0xEAB938, alpha: 0.28),
        ctbStripe: Color(hex: 0xEAB938),
        shadowColor: Color.black.opacity(0.55),
        shadowRadius: 20,
        shadowY: 10
    )

    static func resolve(preference: AppThemePreference, systemScheme: ColorScheme) -> ThemeTokens {
        switch preference {
        case .light: return .skyCloudPastel
        case .dark: return .pureNeutralGraphite
        case .system: return systemScheme == .dark ? .pureNeutralGraphite : .skyCloudPastel
        }
    }
}

// MARK: - Hex Color Initializer
extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Main App Canvas Background (Pastel Lab with subtle dots / Pure Graphite)
struct AppCanvasBackground: View {
    let tokens: ThemeTokens

    var body: some View {
        ZStack {
            tokens.canvas
                .ignoresSafeArea()

            if !tokens.isDark {
                // Top-left sky blue radial glow
                RadialGradient(
                    colors: [
                        Color(hex: 0xE0F2FE, alpha: 0.92),
                        Color(hex: 0xE0F2FE, alpha: 0.0)
                    ],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 360
                )
                .ignoresSafeArea()

                // Bottom-right sakura pink radial glow
                RadialGradient(
                    colors: [
                        Color(hex: 0xFFEBF2, alpha: 0.92),
                        Color(hex: 0xFFEBF2, alpha: 0.0)
                    ],
                    center: .bottomTrailing,
                    startRadius: 10,
                    endRadius: 360
                )
                .ignoresSafeArea()

                // Subtle 28pt staggered dual-tone dot matrix (Main App only)
                Canvas { context, size in
                    let spacing: CGFloat = 28
                    let skyDot = Color(hex: 0x7CC6FE, alpha: 0.16)
                    let sakuraDot = Color(hex: 0xFFAEC9, alpha: 0.14)
                    let cols = Int(ceil(size.width / spacing)) + 1
                    let rows = Int(ceil(size.height / spacing)) + 1

                    for row in 0..<rows {
                        for col in 0..<cols {
                            let baseX = CGFloat(col) * spacing
                            let baseY = CGFloat(row) * spacing
                            let rect1 = CGRect(x: baseX, y: baseY, width: 2.2, height: 2.2)
                            context.fill(Path(ellipseIn: rect1), with: .color(skyDot))

                            let rect2 = CGRect(x: baseX + spacing / 2, y: baseY + spacing / 2, width: 2.0, height: 2.0)
                            context.fill(Path(ellipseIn: rect2), with: .color(sakuraDot))
                        }
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Lightweight Widget Background (Strictly < 30MB memory safe, zero Canvas/bitmaps)
struct WidgetCanvasBackground: View {
    let tokens: ThemeTokens

    var body: some View {
        if tokens.isDark {
            tokens.canvas
        } else {
            LinearGradient(
                colors: [
                    Color(hex: 0xE7F5FF),
                    Color(hex: 0xFAFCFF),
                    Color(hex: 0xFFF1F6)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

// MARK: - Primary Button Style (Sky Gradient in Light / High-Contrast Monochrome in Dark)
struct RadarPrimaryButtonStyle: ButtonStyle {
    let tokens: ThemeTokens

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .foregroundStyle(tokens.primaryButtonText)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background {
                if tokens.isDark {
                    RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                        .fill(Color(hex: 0xF2F3F5))
                } else {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [tokens.accentSkyLight, tokens.accentSky],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                            .strokeBorder(tokens.primaryButtonBorder, lineWidth: 1.5)
                    }
                }
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
