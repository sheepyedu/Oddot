import Foundation

#if !ODDOT_MEMORY_TEST || !ODDOT_ASSISTANT_FIXTURE
#error("Run only in the isolated chat directory fixture")
#endif

@MainActor enum DirectoryEdgeChecks {
    private enum Failure: Error { case check(String) }
    private static func check(_ value: Bool, _ reason: String) throws {
        guard value else { throw Failure.check(reason) }
    }

    static func run(_ root: URL) async throws {
        let fm = FileManager.default
        let a = root.appendingPathComponent("A-private/same", isDirectory: true)
        let b = root.appendingPathComponent("B-private/same", isDirectory: true)
        for url in [a, b] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        if OddotEdition.isDeepSeek {
            var profile = DeepSeekPreset.ark.profile()
            profile.baseURL = "https://mock.invalid"
            profile.model = "probe"
            try DeepSeekProviderStore.shared.save(profile, apiKey: "sk-directory-fixture-only", activate: true)
        }
        let app = OddotStore(dataFolder: root.appendingPathComponent("desktop"))
        let memory = MemoryStore(folder: root.appendingPathComponent("memory"))
        app.homeAccess = .full
        guard let aPin = ChatDirectory.local(a), let bPin = ChatDirectory.local(b) else {
            throw Failure.check("fixture directory identity")
        }
        // Feed the actual response parser before any question can go to a provider.
        for provider in [WorkAgent.codex, .antigravity, .claude] {
            let driver = WorkRPC(agent: provider, folder: aPin.url, prompt: "blocked")
            driver.workingDirectory = aPin
            switch provider {
            case .codex:
                driver.accept(["id": 3, "result": ["cwd": aPin.url.path, "thread": ["id": "fixture", "cwd": b.path]] as WorkRPC.Obj])
            case .antigravity:
                driver.accept(["id": 2, "result": ["sessionId": UUID().uuidString, "cwd": b.path]])
            default:
                driver.accept(["type": "system", "subtype": "init", "cwd": b.path])
            }
            do {
                _ = try driver.result()
                throw Failure.check("provider accepted a conflicting cwd")
            } catch WorkIssue.authorization {}
        }
        let question = Entry(user: true, text: "origin", scope: "full", workingDirectory: aPin)
        let origin = ChatLog(entries: [question], workingDirectory: aPin)
        let other = ChatLog(workingDirectory: bPin)
        app.desk.chats = [origin, other]
        app.openChat(other.id)
        let tabs = WorkTabs.shared
        let oldTeams = tabs.homeTeams
        defer { tabs.homeTeams = oldTeams }
        let team = app.collaborationEndpoint(origin.id)
        try check(team.folder == aPin.url && team.homeDirectoryValid && team.teamFields["directory"] as? String == "",
                  "background endpoint used or published the wrong folder")
        let unknown = app.collaborationEndpoint(UUID())
        try check(unknown.folder == nil && !unknown.homeDirectoryValid, "missing chat acquired a directory")

        var received = [URL]()
        let work = WorkSession(defaults: app.chatInput.defaults) { _, _, folder, _, _ in
            received.append(folder)
            return "fixture result"
        }
        work.folder = bPin.url
        app.pending = origin.id
        let plan = WorkChain(chat: origin.id, question: question.id, app: app, session: work)
        let first = try plan.invoke("work_send", arguments: ["task": "implicit", "memory_scope": "off"], app: app)
        try check(first["status"] as? String == "running" && first["directory"] == nil,
                  "Home dispatch exposed a directory or failed")
        let callback = try await plan.collect()
        try check(received == [aPin.url] && callback != nil && callback?.contains("A-private") == false,
                  "Work inherited another editor's cwd or leaked its implicit directory")
        let explicit = WorkChain(chat: origin.id, question: question.id, app: app, session: work)
        _ = try explicit.invoke("work_send", arguments: ["task": "explicit", "directory": b.path, "memory_scope": "off"], app: app)
        _ = try await explicit.collect()
        try check(received == [aPin.url, bPin.url], "explicit Work selection lost")
        app.pending = nil

        // A legacy chat may never have executed a full-access turn. Only its own
        // built-in default can be created for this first implicit child.
        let legacyQuestion = Entry(user: true, text: "old chat", scope: "full")
        let legacy = ChatLog(entries: [legacyQuestion])
        app.desk.chats.append(legacy)
        app.pending = legacy.id
        let legacyPlan = WorkChain(chat: legacy.id, question: legacyQuestion.id, app: app, session: work)
        _ = try legacyPlan.invoke("work_send", arguments: ["task": "default", "memory_scope": "off"], app: app)
        _ = try await legacyPlan.collect()
        try check(received.count == 3 && received.last?.path == app.defaultChatDirectory.path
            && fm.fileExists(atPath: app.defaultChatDirectory.path), "missing built-in Workspace was not prepared")
        app.pending = nil

        let sync = MobileSyncCoordinator(root: root)
        sync.bind(app: app, memories: memory, work: work)
        defer { sync.detach() }
        let phone = MobilePairedDevice(id: UUID().uuidString, name: "fixture", clientIK: Data(), clientPK: Data(),
            pushKey: Data(), pairedAt: Date(), lastSeenAt: Date())
        func rpc(_ op: String, _ body: MobileJSON) async throws -> MobileJSON {
            try await sync.handle(["op": op, "body": body, "op_id": UUID().uuidString], device: phone, sid: "fixture")
        }
        app.openChat(nil, restoring: false)
        let landing = app.chatInput.address
        try check(app.selectChatDirectory(b), "landing selection")
        app.draft = "Mac draft"
        app.chatInput.files = [b.appendingPathComponent("unsent.txt")]
        for (existing, token) in [(true, "DIR_MOBILE_A"), (false, "DIR_MOBILE_NEW")] {
            let result = try await rpc("chat.send", ["text": token, "scope": "selected", "cwd": b.path,
                "chat_id": origin.id.uuidString, "new_chat": !existing])
            guard let id = result.mobileString("chat_id").flatMap(UUID.init(uuidString:)) else {
                throw Failure.check("mobile chat ID")
            }
            try check((existing ? id == origin.id : id != origin.id && id != landing)
                && app.directoryForChat(id)?.path == (existing ? aPin.url : app.defaultChatDirectory).path,
                "phone reused the landing directory or accepted a cwd")
            try await DirectoryHomeChecks.finish(app, id, token, in: nil)
            try check(app.chatID == nil && app.chatInput.address == landing && app.chatInput.folder == bPin.url
                && app.draft == "Mac draft" && app.chatInput.files.count == 1, "phone disturbed the Mac draft")
            let history = try await rpc("chat.get", ["chat_id": id.uuidString])
            let wire = String(decoding: try history.mobileData(), as: UTF8.self)
            try check(!wire.contains("workingDirectory") && !wire.contains("A-private") && !wire.contains("B-private"),
                      "mobile history exposed local paths")
        }
        if OddotEdition.isCodex {
            // The phone's default selected-only turn must allow guidance even
            // when the Mac is set to Full and the original project is offline.
            let offline = root.appendingPathComponent("offline")
            try fm.moveItem(at: a, to: offline)
            let start = try await rpc("chat.send", ["text": "DIR_MOBILE_GUIDE", "chat_id": origin.id.uuidString])
            guard let turn = start.mobileString("turn_id") else { throw Failure.check("phone turn") }
            let guide: MobileJSON = ["chat_id": origin.id.uuidString, "turn_id": turn, "text": "DIR_STEER"]
            var accepted = false
            for _ in 0..<100 where !accepted && app.isChatPending(origin.id) {
                try await Task.sleep(for: .milliseconds(40))
                let receipt = try await rpc("chat.steer", guide)
                accepted = receipt.mobileBool("accepted") == true
                if receipt.mobileString("status") != "declined" { break }
            }
            try check(accepted, "Mac Full must not block the phone's selected-only guidance")
            try await DirectoryHomeChecks.waitForTurn(app, origin.id)
            let entries = app.desk.chats.first(where: { $0.id == origin.id })?.entries.suffix(3) ?? []
            try check(entries.map(\.text) == ["DIR_MOBILE_GUIDE", "DIR_STEER", "DIR_MOBILE_GUIDE restricted"]
                && entries.allSatisfy { $0.scope == "selected" && $0.workingDirectory == aPin }
                && app.draft == "Mac draft" && app.chatInput.folder == bPin.url && app.effectiveHomeAccess == .full,
                "phone guidance changed scope or disturbed another draft")
            try fm.moveItem(at: offline, to: a)
        }
        app.setHomeGroup(WorkPeerGroup(), chat: landing)
        try check(app.activeChat?.workingDirectory == bPin, "first group ignored landing selection")
        app.openChat(nil, restoring: false)
        try check(app.selectChatDirectory(a), "voice directory")
        let voice = app.voice
        try voice.openFixture(app: app, memory: memory, engine: .local)
        try check(app.activeChat?.workingDirectory == aPin, "voice did not pin a new chat")
        voice.receiveFixture(["type": "final", "text": "voice request"])
        try check(app.activeChat?.entries.last?.workingDirectory == aPin, "voice row lost directory")
        voice.cancel() // Synchronous cancellation precedes the fixture's text-model task.

        app.pending = origin.id
        guard let latest = app.desk.chats.first(where: { $0.id == origin.id })?.entries.last(where: { $0.user && $0.guidance != true }) else {
            throw Failure.check("mobile question missing")
        }
        let delayed = WorkChain(chat: origin.id, question: latest.id, app: app, session: work)
        _ = try delayed.invoke("work_send", arguments: ["task": "queued", "memory_scope": "off"], app: app)
        try fm.moveItem(at: a, to: root.appendingPathComponent("moved"))
        try fm.createDirectory(at: a, withIntermediateDirectories: false)
        _ = try await delayed.collect()
        try check(received.count == 3 && work.launches.last?.status == .failed && !team.homeDirectoryValid
            && app.collaborationEndpoint(origin.id).folder == nil, "replaced directory reached the executor")
        app.pending = nil
        do {
            _ = try await WorkBridge.invoke("codex", WorkRPC.arguments, at: aPin.url, timeout: 2, workingDirectory: aPin)
            throw Failure.check("legacy launch accepted a replacement directory")
        } catch WorkIssue.authorization {}
        do {
            try voice.openFixture(app: app, memory: memory, engine: .local)
            throw Failure.check("voice accepted a replacement directory")
        } catch WorkIssue.authorization {}
        print("PASS phone draft isolation, voice, Home collaboration, Work overrides and directory replacement")
    }
}
