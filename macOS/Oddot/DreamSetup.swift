import Foundation

/// A confirmed scope is saved only after two separate user actions.
struct DreamSetup: Codable, Equatable {
    static let defaultDays = 30
    enum Stage: String, Codable { case selecting, deferred, authorized }
    var stage: Stage = .selecting
    var days: Int?
    var chosenAt: Date?
    var confirmedIDs: [String]?
    var runID: UUID?
    var accountStamp: String?
    var completedNotice: Bool?
    var scopeRevision:String?
    static func fingerprint(_ ids:Set<String>, root:URL) -> String {
        var data = Data()
        let scopes = WorkSourceScope.snapshot(ids,root:root,dreaming:true)
        // The first-pass writer rechecks this fingerprint before publication.
        // Preserve old text-only fingerprints when no media grant is active.
        for source in MediaQueueStore.grants(ids, root: root).sorted() {
            data.append(Data("media:\(source)\0".utf8))
        }
        for id in ids.sorted() {
            if let stamp=scopes[id]?.signature {data.append(Data(stamp.utf8))}
            data.append(Data(id.utf8))
            if let scope = WeChatImportScope.dreamScope(id, root: root) { data.append(Data(scope.utf8)) }
            for name in ["settings.json","selection.json","binding.json"] {
                let url = root.appendingPathComponent(id).appendingPathComponent(name)
                if let bytes = try? LocalConnector.read(url,max:2_097_152) {
                    data.append(Data(DreamCompletion.digest(bytes).utf8))
                }
            }
        }
        return DreamCompletion.digest(data)
    }

    static func span(_ count: Int) -> TimeInterval { Double(count) * 86400 }
    static func days(from start: Date, to end: Date) -> Int? {
        [7, 30].first { abs(end.timeIntervalSince(start) - span($0)) < 0.001 }
    }
    static func file(_ home: URL) -> URL {
        DreamHistory.file(home).deletingLastPathComponent().appendingPathComponent("setup-v1.json")
    }
    static func load(_ home: URL) throws -> Self {
        let url = Self.file(home)
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        let value = try JSONDecoder().decode(Self.self, from: LocalConnector.read(url, max: 8192))
        guard
            value.stage == .authorized
                ? ([7, 30].contains(value.days ?? 0) && value.chosenAt != nil) : value.days == nil
        else { throw MemoryTools.Issue.invalidArguments }
        return value
    }
    static func save(days: Int?, home: URL, selected:Set<String>? = nil, account:String? = nil,
                     resuming: Bool = false) throws {
        if let days, days != defaultDays { throw MemoryTools.Issue.invalidArguments }
        let value = Self(stage: days == nil ? .deferred : .authorized, days: days, chosenAt: Date(),
            confirmedIDs:selected?.sorted(),runID:selected == nil ? nil : UUID(),accountStamp:account,
            completedNotice:resuming && days != nil ? true : nil,
            scopeRevision:selected.map { fingerprint($0,root:home.deletingLastPathComponent()) })
        try value.store(home)
    }
    func store(_ home:URL) throws {
        let value = self
        let url = Self.file(home)
        let folder = url.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = folder.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temporary) }
        let data = try JSONEncoder().encode(value)
        guard fm.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
            try Data(contentsOf: temporary) == data, rename(temporary.path, url.path) == 0
        else { throw MemoryTools.Issue.unavailable }
    }
}

@MainActor extension OddotStore {
    /// Only the desktop hosts onboarding. MCP helpers and transaction snapshots do not navigate.
    func prepareFirstDream(engine configured: DreamingEngine? = nil) {
        let engine = configured ?? DreamingEngine.shared
        guard firstDream == nil else { return }
        do {
            var state = try engine.selection(home)
            didCompleteFirstDream = try engine.hasCompletedFirstDream(home)
            if didCompleteFirstDream && state.stage == .selecting {
                state = DreamSetup(stage: .deferred)
            }
            if OddotEdition.isDeepSeek, state.stage == .authorized, state.accountStamp != dreamAccountStamp {
                state = DreamSetup(stage: .deferred)
                try state.store(home)
            }
            firstDream = state
            if state.runID != nil, state.completedNotice != true,
               let existing = try? DreamHistory.read(home), existing.cursor != nil {
                finishFirstNotice()
            }
            if !didCompleteFirstDream && (state.stage == .selecting || (state.stage == .deferred && tour.pending(.connectors) != nil)) {
                navigate(.page(.connectors))
                if state.stage == .selecting && tour.pending(.connectors) == nil && !tour.ended(.connectors) {
                    initialPermissionOffer = true
                    firstPanel = .permissions
                }
                offerDream = false
            }
        } catch { flash(t("无法读取首次追溯设置，已暂停首次整理。", "Couldn't read first-pass settings. Initialization is on hold.")) }
    }
    func finishFirstNotice() {
        didCompleteFirstDream = true
        firstRunning=false
        guard var setup=firstDream, setup.runID != nil, setup.completedNotice != true else{return}
        setup.completedNotice=true
        do {try setup.store(home)} catch {return}
        firstDream=setup
        if section == .oddot && mode == .chat && chatID == nil && !composing && !voice.active {
            firstReady = true
        } else {
            flash(t("首次整理已完成，可以查看记忆了。", "First Dream complete. Your memories are ready."))
        }
        #if !ODDOT_MEMORY_TEST && !ODDOT_PREVIEW && !ODDOT_ASSISTANT_FIXTURE
        Task { await DreamNotifications.shared.notifyReady(self) }
        #endif
    }
    var needsDreamConfirmation: Bool { firstDream.map { $0.stage != .authorized } == true }
    var needsFirstDream: Bool { needsDreamConfirmation && !didCompleteFirstDream }
    func requireDreamConfirmation() {
        guard OddotEdition.isDeepSeek else { return }
        DreamRuntime.shared.cancelForProviderChange(self)
        firstRunning = false
        firstSelection.removeAll()
        firstPanel = nil
        let deferred = DreamSetup(stage: .deferred)
        firstDream = deferred
        do { try deferred.store(home) } catch { flash(t("无法保存整理设置。", "Could not save Dream settings.")); return }
        flash(t("模型服务已变化，整理已暂停。请重新确认资料范围和接收方。",
                "Dreaming paused after a provider change. Confirm the sources and destination again."))
    }
    var dreamRouteAuthorized: Bool {
        guard OddotEdition.isDeepSeek else { return true }
        guard let route = DeepSeekHarness.interactiveConfig,
              let setup = try? DreamSetup.load(home), setup.stage == .authorized else { return false }
        return setup.accountStamp == route.routeDigest
    }
    var dreamAccountStamp:String {
        if OddotEdition.isDeepSeek { return DeepSeekHarness.interactiveConfig?.routeDigest ?? "unconfigured" }
        let plan = account?.plan ?? ""
        return DreamCompletion.digest(Data((plan + "|" + String(ConnectorAI.enabled) + "|" + String(DreamCompletion.generationForScope)).utf8))
    }
    func returnToFirstDream() {
        guard needsDreamConfirmation else {return}
        firstPanel = .sources
    }
    func confirmFirstScope(_ ids:Set<String>,engine:DreamingEngine?=nil) -> Bool {
        guard needsDreamConfirmation, (!OddotEdition.isDeepSeek || homeProviderReady), pending == nil, homeAccess == .full, !ids.isEmpty else {return false}
        let current = (engine ?? .shared).loadSources()
        guard current == ids else {return false}
        firstSelection=ids
        firstSignature=DreamSetup.fingerprint(ids,root:home.deletingLastPathComponent())
        firstAccount=dreamAccountStamp
        firstPanel = .confirm
        return true
    }
    func openFirstProgress() {
        section = .oddot
        mode = .chat
        firstPanel = nil
        firstRunning = true
    }
    @discardableResult
    func chooseFirstDream(_ days: Int?, engine configured: DreamingEngine? = nil) -> Bool {
        let engine = configured ?? DreamingEngine.shared
        do {
            let current = try engine.selection(home)
            guard current.stage != .authorized, engine.job == nil else {
                firstDream = current
                offerDream = false
                return false
            }
            if days != nil {
                guard firstPanel == .confirm, (!OddotEdition.isDeepSeek || homeProviderReady), !firstSelection.isEmpty, engine.loadSources() == firstSelection,
                      firstAccount == dreamAccountStamp, homeAccess == .full, pending == nil,
                      firstSignature == DreamSetup.fingerprint(firstSelection,root:home.deletingLastPathComponent())
                else {firstPanel = .sources;return false}
            }
            // Recheck durable evidence at confirmation time. Never turn a
            // resume decision into a new full-history authorization.
            let completed = try engine.hasCompletedFirstDream(home)
            guard days == nil || completed == didCompleteFirstDream else {
                didCompleteFirstDream = completed
                firstPanel = .sources
                return false
            }
            try DreamSetup.save(days: days, home: home, selected:days == nil ? nil : firstSelection,
                                account:days == nil ? nil : firstAccount, resuming:completed)
            firstSelection.removeAll()
            firstPanel = nil
            firstDream = try engine.selection(home)
            offerDream = false
            if days != nil {
                if completed { firstRunning = false }
                else { openFirstProgress() }
            }
            return true
        } catch {
            flash(t("未能保存首次追溯设置，尚未开始。", "Couldn't save the history range. No pass started."))
            return false
        }
    }
}
