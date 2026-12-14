import SwiftUI

struct OperatorBadge: View {
    let routeNo: String
    let operatorKind: RouteOperatorKind
    let tokens: ThemeTokens
    var compact: Bool = false
    var fixedWidth: CGFloat? = nil

    var body: some View {
        HStack(spacing: 5) {
            if operatorKind == .joint {
                // 3pt dual red+yellow vertical bar for joint-operated routes
                VStack(spacing: 0) {
                    tokens.kmbStripe
                    tokens.ctbStripe
                }
                .frame(width: 3, height: compact ? 12 : 16)
                .clipShape(Capsule())
            }

            Text(routeNo)
                .font(.system(compact ? .caption : .subheadline, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(textColor)
        }
        .padding(.vertical, compact ? 3 : 4)
        .padding(.horizontal, compact ? 8 : 10)
        .frame(minWidth: fixedWidth)
        .background(
            Capsule()
                .fill(backgroundColor)
        )
        .overlay(
            Capsule()
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .fixedSize(horizontal: fixedWidth == nil, vertical: true)
    }

    private var textColor: Color {
        switch operatorKind {
        case .kmb: return tokens.kmbText
        case .ctb: return tokens.ctbText
        case .joint: return tokens.textPrimary
        }
    }

    private var backgroundColor: Color {
        switch operatorKind {
        case .kmb: return tokens.kmbBg
        case .ctb: return tokens.ctbBg
        case .joint: return tokens.controlSurface
        }
    }

    private var borderColor: Color {
        switch operatorKind {
        case .kmb: return tokens.kmbBorder
        case .ctb: return tokens.ctbBorder
        case .joint: return tokens.borderStrong
        }
    }
}

/// Mini single-character operator tag (`九` / `城`) shown beside ETAs on joint routes.
struct MiniOperatorTag: View {
    let busOperator: BusOperator
    let tokens: ThemeTokens

    var body: some View {
        Text(busOperator.shortBadge)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(busOperator == .kmb ? tokens.kmbText : tokens.ctbText)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(
                Capsule()
                    .fill(busOperator == .kmb ? tokens.kmbBg : tokens.ctbBg)
            )
            .fixedSize()
    }
}
