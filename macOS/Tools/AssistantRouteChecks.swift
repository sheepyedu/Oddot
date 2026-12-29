import Foundation

#if !ODDOT_ASSISTANT_FIXTURE || !ODDOT_MEMORY_TEST
#error("Use check-assistant.sh --routing-only with synthetic data")
#endif

@MainActor enum AssistantRouteChecks {
    struct Failure: Error { let reason: String }
    static func check(_ ok: Bool, _ reason: String) throws {
        if !ok { throw Failure(reason: reason) }
    }
    static func blocked(_ operation: () async throws -> String) async throws {
        do {
            _ = try await operation()
            throw Failure(reason: "stale or missing provider accepted")
        } catch WorkIssue.authorization {}
    }

    static func run(_ root: URL) async throws {
        guard let base = ProcessInfo.processInfo.environment["ODDOT_ROUTE_BASE"],
              URL(string: base)?.host == "127.0.0.1", !DeepSeekHarness.isActive,
              WorkBridge.resolve("codex")?.hasSuffix("/mock-assistant") == true else {
            throw Failure(reason: "isolated Codex fixture required")
        }
        let api = ConnectorAI(url: base, model: "route-fixture-model", key: "route-fixture-token", credentialRevision: UUID())
        defer { ConnectorAI.fixture.withLock { $0 = nil } }
        let home = root.appendingPathComponent("desktop")
        let app = OddotStore(dataFolder: home)
        let login = try AssistantRoute.current()
        try check(try await WorkBridge.ask(prompt: "ROUTE_LOGIN") == "local", "local login")
        ConnectorAI.fixture.withLock { $0 = api }
        try check(!login.stillSelected, "local login preview invalidated by API")
        try check(try await WorkBridge.execute(prompt: "ROUTE_WORK", agent: .codex, at: root, access: .restricted) == "local",
                  "ordinary Work must not use assistant API")
        let preview = try AssistantRoute.current()
        try check(preview.destination.contains(base) && preview.destination.contains(api.model), "preview URL and model")
        let person = MemoryRecord(title: "Sample", body: "ROUTE_PERSON", category: .people)
        guard let notes = PeopleSummaryInput(id: person.id, selected: [], library: [person], english: true) else {
            throw Failure(reason: "person preview unavailable")
        }
        try check(try await notes.summarize(using: preview) == "received ROUTE_PERSON", "person route")
        let book = BriefingStore()
        let now = Date()
        let review = BriefingKey(.review, day: now, home: home)
        for (kind, marker) in [(BriefingKind.review, "ROUTE_REVIEW"), (.guide, "ROUTE_GUIDE")] {
            let key = BriefingKey(kind, day: now, home: home)
            let request = BriefingRequest(key: key, prompt: kind.prompt(marker, english: true))
            try check(request.route?.destination == preview.destination, "briefing preview")
            book.start(request)
            while book.running[key] != nil { try await Task.sleep(for: .milliseconds(10)) }
            try check(book.pages[key]?.body == "received " + marker, "briefing route")
        }
        let planner = app.planner
        planner.input = "ROUTE_CHAT"
        await planner.chat(app, includeTasks: false)
        try check(planner.history.selectedChat?.turns.last?.answer == "received ROUTE_CHAT", "planner chat route")
        for (seconds, marker) in [(-2.0, "ROUTE_WEB"), (-1.0, "ROUTE_TASKS")] {
            let job = TodoSchedule(prompt: marker, date: now.addingTimeInterval(seconds), frequency: .once,
                                   web: true, todos: marker == "ROUTE_TASKS")
            try check(planner.save(job), "save schedule")
        }
        let restart = TodoPlanner(home: home)
        try check(restart.jobs.allSatisfy { $0.assistantRouteDigest == preview.routeDigest }, "saved recipient survives restart")
        await restart.tick(app, now: now, notify: false)
        try check(restart.jobs.count == 2 && restart.jobs.allSatisfy { $0.result == "received " + $0.prompt }, "scheduled recipients")
        let raw = try String(contentsOf: home.appendingPathComponent("todo-schedules-v1.json"), encoding: .utf8)
        try check(!raw.contains(api.key), "no plaintext key in schedules")
        print("PASS person, review, guide, planner chat, restarted scheduled web and to-do context, local login and Work")

        let stale = BriefingRequest(key: review, prompt: "ROUTE_STALE")
        let draft = HomeSchedule.decode(["minutes": 1, "prompt": "ROUTE_STALE"])!
        try check(HomeSchedule.confirmation(draft, en: true).title.contains(base), "Home schedule preview")
        try check(restart.save(TodoSchedule(prompt: "ROUTE_STALE", date: now)), "pending schedule")
        for change in ["path", "model", "credential", "invalid", "disabled"] {
            var changed = api
            switch change {
            case "path": changed.url += "/changed"
            case "model": changed.model += "-changed"
            case "credential": changed.credentialRevision = UUID()
            case "invalid": changed.key = ""
            default: break
            }
            let replacement = change == "disabled" ? nil : changed
            ConnectorAI.fixture.withLock { $0 = replacement }
            try check(!preview.stillSelected && !restart.save(draft), "configuration change invalidates preview and schedule")
            try await blocked { try await notes.summarize(using: preview) }
            if change == "invalid" { try await blocked { try await WorkBridge.ask(prompt: "ROUTE_INVALID") } }
        }
        book.start(stale)
        while book.running[review] != nil { try await Task.sleep(for: .milliseconds(10)) }
        try check(book.issues[review] == .authorization && book.pages[review]?.body == "received ROUTE_REVIEW",
                  "stale briefing blocked without replacing previous result")
        await restart.tick(app, now: now, notify: false)
        try check(restart.jobs.contains { $0.prompt == "ROUTE_STALE" && $0.failed && !$0.enabled }, "stale schedule paused")

        let legacy = TodoSchedule(prompt: "ROUTE_LEGACY", date: now)
        try check(restart.commit([legacy]), "legacy job")
        var count = 0
        restart.executor = { _, _ in count += 1; return "legacy local login" }
        await restart.tick(app, now: now, notify: false)
        try check(count == 1, "legacy login schedule works")
        ConnectorAI.fixture.withLock { $0 = api }
        try check(restart.commit([legacy]), "legacy API job")
        await restart.tick(app, now: now, notify: false)
        try check(count == 1 && restart.jobs.first?.failed == true, "legacy job never opts in to custom API silently")

        let hooks = OddotHookRegistry.shared
        hooks.setTesting([.modelInput])
        defer { hooks.setTesting([]) }
        await hooks.register(point: .modelInput, id: "switch-provider") { payload in
            ConnectorAI.fixture.withLock { $0 = nil }
            return payload
        }
        try await blocked { try await WorkBridge.ask(prompt: "ROUTE_CHANGED") }
        try check(!ConnectorAI.enabled, "hook switched provider")
        await hooks.unregister(point: .modelInput, id: "switch-provider")
        print("PASS stale path, model, credential revision, unavailable credentials, disabled API, legacy jobs and mid-hook changes")
    }
}
