import WidgetKit
import SwiftUI

struct HomeRadarWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var systemScheme
    let entry: RadarWidgetEntry

    private var tokens: ThemeTokens {
        ThemeTokens.resolve(preference: entry.themePreference, systemScheme: systemScheme)
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                SmallRadarWidgetView(entry: entry, tokens: tokens)
            case .systemMedium:
                MediumRadarWidgetView(entry: entry, tokens: tokens)
            case .accessoryRectangular:
                LockScreenRadarView(entry: entry)
            default:
                SmallRadarWidgetView(entry: entry, tokens: tokens)
            }
        }
        .containerBackground(for: .widget) {
            if family == .accessoryRectangular {
                Color.clear
            } else {
                WidgetCanvasBackground(tokens: tokens)
            }
        }
    }
}

struct HomeRadarWidget: Widget {
    let kind: String = AppConstants.widgetKind

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: KumoWidgetConfigurationIntent.self,
            provider: RadarTimelineProvider()
        ) { entry in
            HomeRadarWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Kumo")
        .description("即時定位，一眼看清最快回家的九巴與城巴到站倒數。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

@main
struct TransitWidgetBundle: WidgetBundle {
    var body: some Widget {
        HomeRadarWidget()
    }
}
