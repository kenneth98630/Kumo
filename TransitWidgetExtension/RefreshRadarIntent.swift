import Foundation
import AppIntents
import WidgetKit

struct KumoWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Kumo 小組件設定"
    static var description = IntentDescription("免費自簽時直接貼上主 App 複製的 KUMO2 短配置碼（免刪舊碼，自動取最新配置）。")

    @Parameter(
        title: "配置碼（直接貼上即可）",
        inputOptions: String.IntentInputOptions(
            capitalizationType: .none,
            multiline: false,
            autocorrect: false,
            smartQuotes: false,
            smartDashes: false
        )
    )
    var syncCode: String?
}

struct RefreshRadarIntent: AppIntent {
    static var title: LocalizedStringResource = "重新整理 Kumo"
    static var description = IntentDescription("即時更新定位與香港巴士到站時間")

    func perform() async throws -> some IntentResult {
        // Trigger WidgetKit timeline reload directly so RadarTimelineProvider runs a single fresh GPS + ETA fetch
        // (avoids double GPS/API requests and WidgetKit 30s timeout).
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct CycleDestinationIntent: AppIntent {
    static var title: LocalizedStringResource = "切換目的地"
    static var description = IntentDescription("依序輪換至下一個已儲存的目的地並更新到站時間")

    func perform() async throws -> some IntentResult {
        _ = AppGroupStore.shared.cycleToNextDestination(source: "Widget")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
