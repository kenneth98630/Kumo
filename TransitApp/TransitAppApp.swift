import SwiftUI
import WidgetKit

@main
struct TransitAppApp: App {
    @StateObject private var viewModel = RadarViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeRadarView(viewModel: viewModel)
                .preferredColorScheme(preferredScheme(for: viewModel.preferences.theme))
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task {
                            await viewModel.bootstrapIfNeeded()
                        }
                    }
                }
        }
    }

    private func preferredScheme(for pref: AppThemePreference) -> ColorScheme? {
        switch pref {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
