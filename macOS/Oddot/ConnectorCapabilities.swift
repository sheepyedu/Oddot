/// A view of one catalog row, never a grant. Keep the instance ID for all
/// access checks. Only provider-level feature detection may use the base ID.
struct ConnectorCapabilities: Sendable {
    enum Cache: Equatable, Sendable {
        case none, managed, wechat, extra, open(slug: String)

        // WorkSourceScope can pin the account and selection of these families.
        var supportsWork: Bool { self == .managed || self == .wechat }

        func permitsQuery(includePrivate: Bool) -> Bool {
            self == .managed || (includePrivate && self != .none)
        }
    }

    // Use the full registries, including existing connections from an older
    // catalog. Installation and the per-edition archive flag are separate gates.
    private static let extraIDs = ExtraSource.ids
    static func cache(for id: String) -> Cache {
        if ConnectorInfo.managedSources.contains(ConnectorAccount.provider(id)) { return .managed }
        if id == "wechat" { return .wechat }
        if extraIDs.contains(id) { return .extra }
        if let slug = OpenConnector.slug(fromRuntimeID: id) { return .open(slug: slug) }
        return .none
    }

    private let item: ConnectorInfo
    init(_ item: ConnectorInfo) { self.item = item }

    var cache: Cache { Self.cache(for: item.id) }
    var mediaID: String? { MultimodalConfigStore.canonicalID(item.id) }
    var enabled: Bool {
        item.connected && item.selected && !item.paused && !item.readOnlyArchive
            && item.timing.enabled && (item.id != "orca" || item.timing.orcaLink == true)
    }

    // Status digests can be shown even if private snapshot access is off.
    var healthy: Bool { enabled && !item.issue }
    private var hasSnapshotConsent: Bool {
        item.id != "wechat" || (item.wechatDreaming && item.wechatPackage != nil)
    }

    // A failed source may be repaired within a Home turn. Its old cache must
    // stay out of the launch grant until the app validates a fresh receipt.
    var homeAuthorized: Bool { enabled && hasSnapshotConsent && cache != .none }
    var home: Bool { homeAuthorized && !item.issue }

    // Legacy local imports retain their UI enrollment but have no queryable
    // cache. A partial non-WeChat cache may still have readable records.
    var enrolled: Bool { enabled && hasSnapshotConsent && (item.id != "wechat" || !item.issue) }
    var dreaming: Bool { enrolled && item.timing.includesInDream(item.id) && item.local == nil && cache != .none }
    var work: Bool { enrolled && cache.supportsWork }

    enum HomeSync: String, Sendable {
        case onDemand = "on_demand"
        case notConnected = "not_connected"
        case manualImport = "manual_import"
        case paused, disabled
        case wechatAccessRequired = "wechat_access_required"
        case setupRequired = "setup_required"
        case interactiveOnly = "interactive_only"

        var reason: String? { self == .onDemand ? nil : rawValue }
    }

    // Resolve the installed helper and saved location only for sync requests.
    // Merely checking a read capability never prepares a command.
    var homeSync: HomeSync {
        syncPolicy(needsLocation: item.needsSyncLocation, hasCommand: item.manualSyncArguments != nil)
    }

    func syncPolicy(needsLocation: Bool, hasCommand: @autoclosure () -> Bool) -> HomeSync {
        guard item.connected else { return .notConnected }
        if item.readOnlyArchive || item.id == "x" || item.id == "oddot" { return .manualImport }
        if item.paused { return .paused }
        guard enabled else { return .disabled }
        guard hasSnapshotConsent else { return .wechatAccessRequired }
        if item.awaitingSelection || needsLocation { return .setupRequired }
        // No arbitrary clipboard reads or purchases of transcription time.
        if item.openConnector?.manifest.runtime.kind == "clipboard" || RecordingSync.isRecordingSource(item.id) {
            return .interactiveOnly
        }
        if item.local != nil { return .manualImport }
        switch cache {
        case .none: return .manualImport
        case .open: return item.openConnector == nil ? .manualImport : .onDemand
        case .extra: return .onDemand
        case .managed, .wechat:
            return item.id == "eml" || hasCommand() ? .onDemand : .manualImport
        }
    }
}

extension ConnectorInfo {
    var capabilities: ConnectorCapabilities { ConnectorCapabilities(self) }
}
