import Foundation
import AppIntents
import WidgetKit

struct RefreshRadarIntent: AppIntent {
    static var title: LocalizedStringResource = "重新整理 Kumo"
    static var description = IntentDescription("即時更新定位與香港巴士到站時間")

    func perform() async throws -> some IntentResult {
        if BusIndexStore.shared.hasLocalIndex {
            _ = await RadarEngine.shared.refreshSnapshot(source: "Widget")
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct CycleDestinationIntent: AppIntent {
    static var title: LocalizedStringResource = "切換目的地"
    static var description = IntentDescription("依序輪換至下一個已儲存的目的地並更新到站時間")

    func perform() async throws -> some IntentResult {
        _ = AppGroupStore.shared.cycleToNextDestination(source: "Widget")
        if BusIndexStore.shared.hasLocalIndex {
            _ = await RadarEngine.shared.refreshSnapshot(source: "Widget")
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
