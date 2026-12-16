import Foundation

enum SyncCodeApplyResult {
    case empty
    case unchanged
    case applied
    case invalid
}

final class AppGroupStore {
    static let shared = AppGroupStore()

    private let defaults: UserDefaults
    let isAppGroupAvailable: Bool
    let resolvedAppGroupID: String
    let containerURL: URL
    let bundleIdentifier: String
    let provisionedAppGroups: [String]
    let triedCandidates: [String]

    private enum Keys {
        static let preferences = "radar.preferences.v1"
        static let destinations = "radar.destinations.v1"
        static let pinnedRoutes = "radar.pinnedRoutes.v1"
        static let snapshot = "radar.snapshot.v1"
        static let lastLocation = "radar.lastLocation.v1"
        static let diagnostics = "radar.diagnostics.v1"
        static let lastSyncCodeHash = "radar.lastSyncCodeHash.v1"
        static let lastSyncCodeVersion = "radar.lastSyncCodeVersion.v1"
    }

    private enum Files {
        static let preferences = "kumo_preferences.json"
        static let destinations = "kumo_destinations.json"
        static let pinnedRoutes = "kumo_pinned_routes.json"
        static let snapshot = "kumo_snapshot.json"
        static let lastLocation = "kumo_last_location.json"
        static let diagnostics = "kumo_diagnostics.json"
    }

    private let ioLock = NSRecursiveLock()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {
        self.bundleIdentifier = Bundle.main.bundleIdentifier ?? "(unknown)"
        let provGroups = Self.readAllProvisionedAppGroups()
        self.provisionedAppGroups = provGroups

        let candidates = Self.discoverAppGroupCandidates(provisionedGroups: provGroups)
        self.triedCandidates = candidates

        var matchedID: String?
        var matchedURL: URL?

        // Strictly verify containerURL != nil (UserDefaults(suiteName:) alone silently falls back!)
        for candidate in candidates {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) {
                matchedID = candidate
                matchedURL = url
                break
            }
        }

        if let matchedID, let matchedURL {
            self.resolvedAppGroupID = matchedID
            self.containerURL = matchedURL
            self.defaults = UserDefaults(suiteName: matchedID) ?? .standard
            self.isAppGroupAvailable = true
        } else {
            self.resolvedAppGroupID = candidates.first ?? AppConstants.appGroupID
            self.defaults = .standard
            self.containerURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.isAppGroupAvailable = false
        }
    }

    /// Compact 1-line diagnostic tail for Widget empty states (e.g. `G:eradar · C:NIL · D:2 · K2 · Q:13/0`)
    func widgetDiagnosticTag(
        syncStatus: SyncCodeApplyResult? = nil,
        dbReady: Bool = true,
        queriedCount: Int? = nil,
        liveCount: Int? = nil
    ) -> String {
        var parts: [String] = []
        if syncStatus == .invalid {
            parts.append("CODE:ERR")
        }
        if !dbReady {
            parts.append("DB:ERR")
        }
        let tail = String(resolvedAppGroupID.suffix(6))
        let cFlag = isAppGroupAvailable ? "OK" : "NIL"
        let dCount = loadDestinations().count
        parts.append("G:\(tail)")
        parts.append("C:\(cFlag)")
        parts.append("D:\(dCount)")
        if let ver = defaults.string(forKey: Keys.lastSyncCodeVersion), !ver.isEmpty {
            parts.append(ver)
        }
        if let q = queriedCount, let l = liveCount {
            parts.append("Q:\(q)/\(l)")
        }
        return parts.joined(separator: " · ")
    }

    /// Generates a compact `KUMO1:...` sync code for free-sideloaded widgets when App Group is unavailable.
    func generateSyncCode() -> String? {
        WidgetSyncCode.encode(
            destinations: loadDestinations(),
            pinnedRoutes: loadPinnedRoutes(),
            preferences: loadPreferences()
        )
    }

    /// Decodes and caches a pasted `KUMO1:...` sync code into the Widget's shared extension sandbox.
    /// Uses SHA256 hash deduplication so later `CycleDestinationIntent` switches are never overwritten.
    @discardableResult
    func applySyncCodeIfChanged(_ rawCode: String?) -> SyncCodeApplyResult {
        // When native App Group is healthy (C:OK), never let a stale Widget syncCode overwrite live shared data.
        guard !isAppGroupAvailable else { return .unchanged }
        guard let rawCode else { return .empty }
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        // Tear-proof newest-wins extraction: hash ONLY the winning canonical KUMO2 token
        // so leftover torn text never breaks activeDestinationID persistence!
        guard let extracted = WidgetSyncCode.extractLatest(from: rawCode) else {
            return .invalid
        }

        let hash = WidgetSyncCode.sha256Hex(extracted.canonicalCode)
        if defaults.string(forKey: Keys.lastSyncCodeHash) == hash {
            return .unchanged
        }

        let payload = extracted.payload
        saveDestinations(payload.d, source: "SyncCode")
        savePinnedRoutes(payload.p, source: "SyncCode")

        var prefs = loadPreferences()
        prefs.theme = payload.t
        prefs.walkRadiusMeters = payload.r
        prefs.sortStrategy = payload.s
        prefs.blockedRoutes = payload.b
        prefs.walkingPace = payload.w ?? .normal
        prefs.sortMode = payload.m ?? .fastest
        prefs.activeDestinationID = payload.a ?? payload.d.first?.id
        prefs.autoSwitchByTime = payload.asw ?? false
        if let switchHour = payload.sh {
            prefs.homeSwitchHour = switchHour
        }
        savePreferences(prefs, source: "SyncCode")

        defaults.set(hash, forKey: Keys.lastSyncCodeHash)
        defaults.set(extracted.canonicalCode.hasPrefix(WidgetSyncCode.v2Prefix) ? "K2" : "K1", forKey: Keys.lastSyncCodeVersion)
        return .applied
    }

    // MARK: - Sideloadly / SideStore / Xcode Dynamic App Group Discovery
    private static func discoverAppGroupCandidates(provisionedGroups: [String]) -> [String] {
        var candidates: [String] = []
        func appendUnique(_ id: String?) {
            guard let id, !id.isEmpty, !candidates.contains(id) else { return }
            candidates.append(id)
        }

        // 1. Authoritative: embedded.mobileprovision Entitlements -> com.apple.security.application-groups
        for g in provisionedGroups {
            appendUnique(g)
        }

        // 2. Info.plist conventions (Bundle.main + Host .app if running inside .appex)
        for bundle in candidateBundles() {
            if let altGroups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
                for g in altGroups { appendUnique(g) }
            }
            if let infoGroup = bundle.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String {
                appendUnique(infoGroup)
            }
        }

        // 3. Smart Bundle ID derivation (handles BOTH `...TEAMID.widget` AND `...widget.TEAMID`!)
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            for derived in deriveGroupIDs(from: bundleID) {
                appendUnique(derived)
            }
        }
        if let hostBundleID = hostAppBundle()?.bundleIdentifier, !hostBundleID.isEmpty {
            appendUnique("group.\(hostBundleID)")
        }

        // 4. Default constant fallback
        appendUnique(AppConstants.appGroupID)
        return candidates
    }

    /// Strips `.widget` regardless of whether Sideloadly appended the Team ID before or after `.widget`.
    private static func deriveGroupIDs(from bundleID: String) -> [String] {
        var results: [String] = []
        // Case A: com.transitapp.homeradar.TEAMID.widget -> com.transitapp.homeradar.TEAMID
        if bundleID.hasSuffix(".widget") {
            let stripped = String(bundleID.dropLast(".widget".count))
            results.append("group.\(stripped)")
        }
        // Case B: com.transitapp.homeradar.widget.TEAMID -> com.transitapp.homeradar.TEAMID
        if bundleID.contains(".widget.") {
            let stripped = bundleID.replacingOccurrences(of: ".widget.", with: ".")
            results.append("group.\(stripped)")
        }
        // Case C: direct group.<bundleID>
        results.append("group.\(bundleID)")
        return results
    }

    private static func hostAppBundle() -> Bundle? {
        guard Bundle.main.bundleURL.pathExtension == "appex" else { return nil }
        // PlugIns/TransitWidgetExtension.appex -> TransitApp.app
        let hostURL = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return Bundle(url: hostURL)
    }

    private static func candidateBundles() -> [Bundle] {
        var list = [Bundle.main]
        if let host = hostAppBundle() {
            list.append(host)
        }
        return list
    }

    private static func readAllProvisionedAppGroups() -> [String] {
        var groups: [String] = []
        for bundle in candidateBundles() {
            if let found = readAppGroupsFromEmbeddedProvision(in: bundle) {
                for g in found where !groups.contains(g) {
                    groups.append(g)
                }
            }
        }
        return groups
    }

    private static func readAppGroupsFromEmbeddedProvision(in bundle: Bundle) -> [String]? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let rawData = try? Data(contentsOf: url) else {
            return nil
        }

        // Slice binary CMS wrapper directly on Data to extract pure XML plist bytes losslessly
        let startMarker = rawData.range(of: Data("<?xml".utf8))
            ?? rawData.range(of: Data("<plist".utf8))
        guard let startRange = startMarker,
              let endRange = rawData.range(
                of: Data("</plist>".utf8),
                options: [],
                in: startRange.lowerBound..<rawData.endIndex
              ) else {
            return nil
        }

        let plistData = rawData.subdata(in: startRange.lowerBound..<endRange.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return nil
        }
        return groups
    }

    var sqliteDatabaseURL: URL {
        containerURL.appendingPathComponent("bus_index.sqlite")
    }

    // MARK: - Dual-Write / File-First Persistence (Eliminates cross-process cfprefsd caching lag)
    private func readSharedData(fileName: String, defaultsKey: String) -> Data? {
        let fileURL = containerURL.appendingPathComponent(fileName)
        if let fileData = try? Data(contentsOf: fileURL), !fileData.isEmpty {
            return fileData
        }
        return defaults.data(forKey: defaultsKey)
    }

    private func writeSharedData(_ data: Data, fileName: String, defaultsKey: String) {
        let fileURL = containerURL.appendingPathComponent(fileName)
        try? data.write(to: fileURL, options: [.atomic])
        defaults.set(data, forKey: defaultsKey)
    }

    // MARK: - Preferences
    func loadPreferences() -> UserPreferences {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard let data = readSharedData(fileName: Files.preferences, defaultsKey: Keys.preferences),
              let prefs = try? decoder.decode(UserPreferences.self, from: data) else {
            return UserPreferences()
        }
        return prefs
    }

    func savePreferences(_ prefs: UserPreferences, source: String = "MainApp") {
        ioLock.lock()
        defer { ioLock.unlock() }
        if let data = try? encoder.encode(prefs) {
            writeSharedData(data, fileName: Files.preferences, defaultsKey: Keys.preferences)
            touchDiagnosticsWrite(source: source)
        }
    }

    // MARK: - Destinations
    func loadDestinations() -> [SavedDestination] {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard let data = readSharedData(fileName: Files.destinations, defaultsKey: Keys.destinations),
              let list = try? decoder.decode([SavedDestination].self, from: data) else {
            return []
        }
        return list
    }

    func saveDestinations(_ list: [SavedDestination], source: String = "MainApp") {
        ioLock.lock()
        defer { ioLock.unlock() }
        if let data = try? encoder.encode(list) {
            writeSharedData(data, fileName: Files.destinations, defaultsKey: Keys.destinations)
            touchDiagnosticsWrite(source: source)
        }
    }

    // MARK: - Pinned Routes
    func loadPinnedRoutes() -> [PinnedRoute] {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard let data = readSharedData(fileName: Files.pinnedRoutes, defaultsKey: Keys.pinnedRoutes),
              let list = try? decoder.decode([PinnedRoute].self, from: data) else {
            return []
        }
        return Self.deduplicatePinnedRoutes(list)
    }

    func savePinnedRoutes(_ list: [PinnedRoute], source: String = "MainApp") {
        ioLock.lock()
        defer { ioLock.unlock() }
        let cleaned = Self.deduplicatePinnedRoutes(list)
        if let data = try? encoder.encode(cleaned) {
            writeSharedData(data, fileName: Files.pinnedRoutes, defaultsKey: Keys.pinnedRoutes)
            touchDiagnosticsWrite(source: source)
        }
    }

    /// Automatically merges duplicate pinned routes that share the same route, direction,
    /// boarding/alighting stops, transfer Leg 2 route, and destination (differing only in `serviceType`).
    static func deduplicatePinnedRoutes(_ list: [PinnedRoute]) -> [PinnedRoute] {
        var order: [String] = []
        var byKey: [String: PinnedRoute] = [:]
        for item in list {
            let bound = item.boundKMB ?? item.boundCTB ?? ""
            let leg2Route = item.transferLeg?.routeNo.uppercased() ?? ""
            let destKey = item.destinationID?.uuidString ?? "ALL"
            let key = "\(item.routeNo.uppercased())|\(bound)|\(item.boardingStopID)|\(item.alightingStopID ?? "")|\(leg2Route)|\(destKey)"
            if var existing = byKey[key] {
                if item.serviceType == "1" && existing.serviceType != "1" {
                    var promoted = item
                    promoted.alwaysPin = promoted.alwaysPin || existing.alwaysPin
                    byKey[key] = promoted
                } else {
                    existing.alwaysPin = existing.alwaysPin || item.alwaysPin
                    byKey[key] = existing
                }
            } else {
                order.append(key)
                byKey[key] = item
            }
        }
        return order.compactMap { byKey[$0] }
    }

    /// Cycles activeDestinationID to the next saved destination in order (for Widget one-tap switching).
    @discardableResult
    func cycleToNextDestination(source: String = "Widget") -> SavedDestination? {
        let list = loadDestinations()
        guard !list.isEmpty else { return nil }
        var prefs = loadPreferences()
        let current = resolveActiveDestination().destination
        let next: SavedDestination
        if let current, let idx = list.firstIndex(where: { $0.id == current.id }) {
            next = list[(idx + 1) % list.count]
        } else {
            next = list[0]
        }
        prefs.activeDestinationID = next.id
        prefs.autoSwitchByTime = false
        savePreferences(prefs, source: source)
        return next
    }

    // MARK: - Active Destination Resolution (supports Auto-Switch by Hour)
    func resolveActiveDestination(at now: Date = Date()) -> (destination: SavedDestination?, isAuto: Bool) {
        let list = loadDestinations()
        guard !list.isEmpty else { return (nil, false) }
        let prefs = loadPreferences()

        if !prefs.autoSwitchByTime, let activeID = prefs.activeDestinationID,
           let matched = list.first(where: { $0.id == activeID }) {
            return (matched, false)
        }

        if prefs.autoSwitchByTime {
            let hour = Calendar.current.component(.hour, from: now)
            let wantHome = (hour >= prefs.homeSwitchHour || hour < 6)
            if wantHome, let home = list.first(where: { $0.isHome }) {
                return (home, true)
            } else if !wantHome, let work = list.first(where: { !$0.isHome }) {
                return (work, true)
            }
        }

        if let activeID = prefs.activeDestinationID,
           let matched = list.first(where: { $0.id == activeID }) {
            return (matched, false)
        }
        return (list.first(where: { $0.isHome }) ?? list.first, prefs.autoSwitchByTime)
    }

    // MARK: - Cached Radar Snapshot
    func loadSnapshot() -> RadarSnapshot? {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard let data = readSharedData(fileName: Files.snapshot, defaultsKey: Keys.snapshot),
              let snap = try? decoder.decode(RadarSnapshot.self, from: data) else {
            return nil
        }
        return snap
    }

    func saveSnapshot(_ snapshot: RadarSnapshot, source: String) {
        ioLock.lock()
        defer { ioLock.unlock() }
        if let data = try? encoder.encode(snapshot) {
            writeSharedData(data, fileName: Files.snapshot, defaultsKey: Keys.snapshot)
            touchDiagnosticsWrite(source: source)
        }
    }

    // MARK: - Last Known Location
    func loadLastLocation() -> GeoPoint? {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard let data = readSharedData(fileName: Files.lastLocation, defaultsKey: Keys.lastLocation),
              let pt = try? decoder.decode(GeoPoint.self, from: data) else {
            return nil
        }
        return pt
    }

    func saveLastLocation(_ point: GeoPoint) {
        ioLock.lock()
        defer { ioLock.unlock() }
        if let data = try? encoder.encode(point) {
            writeSharedData(data, fileName: Files.lastLocation, defaultsKey: Keys.lastLocation)
        }
    }

    // MARK: - Diagnostics
    func loadDiagnostics() -> DiagnosticsSnapshot {
        ioLock.lock()
        defer { ioLock.unlock() }
        var diag: DiagnosticsSnapshot
        if let data = readSharedData(fileName: Files.diagnostics, defaultsKey: Keys.diagnostics),
           let decoded = try? decoder.decode(DiagnosticsSnapshot.self, from: data) {
            diag = decoded
        } else {
            diag = DiagnosticsSnapshot()
        }
        diag.appGroupAccessible = isAppGroupAvailable
        diag.resolvedAppGroupID = resolvedAppGroupID
        diag.bundleIdentifier = bundleIdentifier
        diag.provisionedAppGroups = provisionedAppGroups
        diag.savedDestinationCount = loadDestinations().count
        if diag.sqliteStopCount == 0, let meta = BusIndexStore.shared.readMetadata() {
            diag.sqliteStopCount = meta.stopCount
            diag.sqliteRouteCount = meta.routeCount
            diag.indexVersion = meta.version
        }
        return diag
    }

    func saveDiagnostics(_ diag: DiagnosticsSnapshot) {
        ioLock.lock()
        defer { ioLock.unlock() }
        var copy = diag
        copy.appGroupAccessible = isAppGroupAvailable
        copy.resolvedAppGroupID = resolvedAppGroupID
        copy.bundleIdentifier = bundleIdentifier
        copy.provisionedAppGroups = provisionedAppGroups
        if let data = try? encoder.encode(copy) {
            writeSharedData(data, fileName: Files.diagnostics, defaultsKey: Keys.diagnostics)
        }
    }

    private func touchDiagnosticsWrite(source: String) {
        ioLock.lock()
        defer { ioLock.unlock() }
        var diag = loadDiagnostics()
        diag.appGroupLastWriteBy = source
        diag.appGroupLastWriteAt = Date()
        saveDiagnostics(diag)
    }
}
