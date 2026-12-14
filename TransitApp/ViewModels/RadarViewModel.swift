import Foundation
import Combine
import SwiftUI
import WidgetKit
import UIKit

@MainActor
final class RadarViewModel: ObservableObject {
    @Published var preferences: UserPreferences
    @Published var destinations: [SavedDestination]
    @Published var snapshot: RadarSnapshot?
    @Published var diagnostics: DiagnosticsSnapshot
    @Published var isRefreshing: Bool = false
    @Published var isSyncingIndex: Bool = false
    @Published var indexErrorMessage: String? = nil

    private let store = AppGroupStore.shared
    private let indexStore = BusIndexStore.shared
    private let engine = RadarEngine.shared
    private var hasBootstrapped = false

    init() {
        self.preferences = AppGroupStore.shared.loadPreferences()
        self.destinations = AppGroupStore.shared.loadDestinations()
        self.snapshot = AppGroupStore.shared.loadSnapshot()
        self.diagnostics = AppGroupStore.shared.loadDiagnostics()
    }

    var hasIndex: Bool {
        indexStore.hasLocalIndex
    }

    var activeDestinationResolution: (destination: SavedDestination?, isAuto: Bool) {
        store.resolveActiveDestination()
    }

    func bootstrapIfNeeded() async {
        engine.requestLocationPermissionIfNeeded()
        if !indexStore.hasLocalIndex && !isSyncingIndex {
            await syncBusIndex()
        }
        if !hasBootstrapped || snapshot == nil {
            hasBootstrapped = true
            await refreshRadar()
        } else if let updated = snapshot?.updatedAt, Date().timeIntervalSince(updated) > 45 {
            await refreshRadar()
        }
    }

    func refreshRadar(triggerHaptic: Bool = false) async {
        guard !isRefreshing else { return }
        if triggerHaptic {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        isRefreshing = true
        let newSnapshot = await engine.refreshSnapshot(source: "MainApp")
        self.snapshot = newSnapshot
        self.diagnostics = store.loadDiagnostics()
        self.isRefreshing = false
        WidgetCenter.shared.reloadAllTimelines()
    }

    func syncBusIndex() async {
        guard !isSyncingIndex else { return }
        isSyncingIndex = true
        indexErrorMessage = nil
        do {
            _ = try await indexStore.syncIndexFromRemote()
            self.diagnostics = store.loadDiagnostics()
            self.isSyncingIndex = false
            await refreshRadar()
        } catch {
            self.indexErrorMessage = error.localizedDescription
            self.diagnostics = store.loadDiagnostics()
            self.isSyncingIndex = false
        }
    }

    func updateTheme(_ newTheme: AppThemePreference) {
        preferences.theme = newTheme
        persistPreferences(reloadWidgets: true)
    }

    func cycleThemeQuickly() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch preferences.theme {
        case .system: updateTheme(.light)
        case .light: updateTheme(.dark)
        case .dark: updateTheme(.system)
        }
    }

    func selectDestination(_ dest: SavedDestination) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        preferences.activeDestinationID = dest.id
        preferences.autoSwitchByTime = false
        persistPreferences(reloadWidgets: true)
        Task { await refreshRadar() }
    }

    func enableAutoDestination() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        preferences.autoSwitchByTime = true
        persistPreferences(reloadWidgets: true)
        Task { await refreshRadar() }
    }

    func upsertDestination(_ dest: SavedDestination) {
        var updated = destinations
        if dest.isHome {
            for i in updated.indices where updated[i].id != dest.id {
                updated[i].isHome = false
            }
        }
        if let idx = updated.firstIndex(where: { $0.id == dest.id }) {
            updated[idx] = dest
        } else {
            updated.append(dest)
        }
        destinations = updated
        store.saveDestinations(updated, source: "MainApp")
        if preferences.activeDestinationID == nil {
            preferences.activeDestinationID = dest.id
            persistPreferences(reloadWidgets: false)
        }
        WidgetCenter.shared.reloadAllTimelines()
        Task { await refreshRadar() }
    }

    func deleteDestination(_ dest: SavedDestination) {
        destinations.removeAll { $0.id == dest.id }
        store.saveDestinations(destinations, source: "MainApp")
        if preferences.activeDestinationID == dest.id {
            preferences.activeDestinationID = destinations.first?.id
            persistPreferences(reloadWidgets: false)
        }
        WidgetCenter.shared.reloadAllTimelines()
        Task { await refreshRadar() }
    }

    func addBlockedRoute(_ routeNo: String) {
        let cleaned = routeNo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty, !preferences.blockedRoutes.contains(cleaned) else { return }
        preferences.blockedRoutes.append(cleaned)
        persistPreferences(reloadWidgets: true)
        Task { await refreshRadar() }
    }

    func removeBlockedRoute(_ routeNo: String) {
        preferences.blockedRoutes.removeAll { $0 == routeNo }
        persistPreferences(reloadWidgets: true)
        Task { await refreshRadar() }
    }

    func persistPreferences(reloadWidgets: Bool = true) {
        store.savePreferences(preferences, source: "MainApp")
        self.diagnostics = store.loadDiagnostics()
        if reloadWidgets {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func reloadDiagnostics() {
        self.diagnostics = store.loadDiagnostics()
    }
}
