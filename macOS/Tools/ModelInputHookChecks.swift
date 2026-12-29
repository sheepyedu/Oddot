import Foundation

/// The assistant fixture uses a private mock executable and synthetic payloads.
@MainActor enum ModelInputHookChecks {
    static func run(_ root: URL) async throws {
        let registry = OddotHookRegistry.shared
        defer { registry.setTesting([]) }
        func install(_ handler: @escaping OddotHookRegistry.Handler) async {
            await registry.register(point: .modelInput, id: "input-test", handler: handler)
        }
        await install { _ in preconditionFailure("inactive handler ran") }
        precondition(ModelInputHooks(.home, .codex) == nil)
        await registry.unregister(point: .modelInput, id: "input-test")
        registry.setTesting([.modelInput])
        let changed = try await ModelInputHooks.checkSample()
        precondition(!changed && registry.counts[.modelInput]?.hits == 1)

        let file = root.appendingPathComponent("hook.txt")
        try Data("ATTACHED_TOKEN".utf8).write(to: file)
        var client = HomeChat(access: .memory, sources: [], directory: root)
        client.fixture = root
        client.files = try WorkFiles([file], .codex)
        let prompt = try client.prompt(question: "HOOK_INPUT", history: [], attachments: [], english: true)
        for deny in [false, true] {
            await install { payload in
                precondition(payload.source == "home" && payload.scope == "codex" && payload.metadata["hasImages"] == "false")
                let value = String(decoding: payload.body, as: UTF8.self)
                var out = payload
                if payload.metadata["field"] == "toolResult" {
                    precondition(value.contains("categories"))
                    if deny { throw WorkIssue.launch }
                    out.body = Data("HOOK_TOOL_OK".utf8)
                } else {
                    precondition(payload.metadata["field"] == "prompt" && value.contains("ATTACHED_TOKEN"))
                    out.body = Data(value.replacingOccurrences(of: "ATTACHED_TOKEN", with: "FIRST_PASS").utf8)
                }
                return out
            }
            await registry.register(point: .modelInput, id: "second") { payload in
                var out = payload
                let text = String(decoding: payload.body, as: UTF8.self)
                out.body = Data(text.replacingOccurrences(of: "FIRST_PASS", with: "SECOND_PASS").utf8)
                return out
            }
            let reply = try await client.run(prompt + (deny ? " HOOK_DROP_TOOL" : ""), stream: ChatStream()) { _ in }
            precondition(reply.text == "HOOK_OK")
        }
        await registry.unregister(point: .modelInput, id: "second")
        precondition(registry.counts[.modelInput]?.failures == 1)

        for source in ["memory", "workFeedback"] {
            var turn = client
            turn.memoryOnly = source == "memory"
            turn.workFeedback = source == "workFeedback" ? "synthetic receipt" : nil
            await install { payload in
                precondition(payload.source == source)
                throw WorkIssue.launch
            }
            do {
                _ = try await turn.run(prompt) { _ in }
                preconditionFailure("sent blocked turn")
            } catch is ModelInputHooks.Blocked {}
        }
        await install { payload in
            precondition(payload.source == "dream")
            throw WorkIssue.launch
        }
        let ticket = DreamCompletion(home: root.appendingPathComponent("hook-dream/desktop"), kind: .organize, identity: "hook-test")
        for _ in 0..<4 {
            do {
                _ = try await ticket.perform("synthetic", corpus: [], allowed: { true }) { _, _ in false }
                preconditionFailure("launched blocked Dreaming request")
            } catch is ModelInputHooks.Blocked {}
        }
        let deferred = try ticket.read()
        precondition(deferred.used == 0 && deferred.issue == "hook_blocked" && deferred.pending == nil)

        await install { payload in
            var out = payload
            switch payload.metadata["field"] {
            case "goalHistory": out.body = Data("new history".utf8)
            case "goalObjective": out.body = Data("new objective".utf8)
            default: preconditionFailure("unexpected field")
            }
            return out
        }
        let captured = ModelInputHooks(.home, .codex)!
        await registry.unregister(point: .modelInput, id: "input-test")
        let request = GoalRequest(objective: "old", scope: "scope", history: "prior", english: true)
        let goal = try await captured.prepare(request)
        precondition(goal.history == "new history" && goal.objective == "new objective" && goal.scope == "scope")

        for body in [Data(), Data([0xff]), Data([0])] {
            await install { payload in
                var out = payload
                out.body = body
                return out
            }
            do {
                _ = try await client.run(prompt, stream: ChatStream()) { _ in }
                preconditionFailure("invalid replacement")
            } catch is ModelInputHooks.Blocked {}
        }
        await install { payload in
            var out = payload
            out.body = Data("你好".utf8)
            return out
        }
        do {
            _ = try await ModelInputHooks(.dream, .codex)!.apply("a", limit: 5)
            preconditionFailure("oversized UTF-8 output")
        } catch WorkIssue.tooLarge {}
        await install { payload in
            precondition(payload.source == "remoteWork")
            try await Task.sleep(for: .seconds(10))
            return payload
        }
        do {
            _ = try await ModelInputHooks(.remoteWork, .codex, timeout: .milliseconds(10))!.apply("synthetic")
            preconditionFailure("timeout allowed the original prompt")
        } catch is ModelInputHooks.Blocked {}
        try await steering(root)
        registry.setTesting([])
        precondition(ModelInputHooks(.home, .codex) == nil)
        await registry.unregister(point: .modelInput, id: "input-test")
        let resumed = try await ticket.perform("synthetic", corpus: [], allowed: { true }) { _, trace in trace }
        let receipt = try ticket.read()
        precondition(receipt.used == 1 && receipt.issue == nil && resumed.completion != nil)
        print("PASS four local hook denials preserve all Dreaming attempts, then resume once after switch-off")
        registry.clearCounts()
        print("PASS model hooks, opt-in, attachment expansion, tool reply, goals, rejection, size and deadline")
    }

    @MainActor private final class Probe {
        var receipts = [Bool?]()
        var outcomes = [WorkRPC.GuidanceResult]()
        var allowed = true
        func record(_ receipt: Bool?) { receipts.append(receipt) }
    }

    private static func wait(_ ready: () -> Bool) async throws {
        for _ in 0..<400 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw WorkIssue.timeout
    }

    private static func steering(_ root: URL) async throws {
        let registry = OddotHookRegistry.shared
        for agent in [WorkAgent.codex, .claude] {
            await registry.register(point: .modelInput, id: "input-test") { payload in
                precondition(payload.source == "home" && payload.scope == agent.rawValue && payload.metadata["field"] == "prompt")
                let text = String(decoding: payload.body, as: UTF8.self)
                if text == "GUIDANCE_DENIED" { throw WorkIssue.authorization }
                if text == "GUIDANCE_TIMEOUT" { try await Task.sleep(for: .seconds(15)) }
                if text == "GUIDANCE_EXPANDED" {
                    var result = payload
                    result.body = Data(repeating: 65, count: 32_001)
                    return result
                }
                precondition(text.contains("GUIDANCE_RAW"))
                var result = payload
                result.body = Data(text.replacingOccurrences(of: "GUIDANCE_RAW", with: "GUIDANCE_FILTERED").utf8)
                return result
            }
            let app = OddotStore(dataFolder: root.appendingPathComponent("guide-" + agent.rawValue + "/desktop"))
            defer { app.cancel() }
            app.homeAccess = .selected
            app.chatInput.agent = agent
            app.chatInput.options = .standard(agent)
            app.draft = "GUIDANCE_RAW"
            app.send(records: [])
            try await wait { app.canSteerCurrentTurn }
            let driver = app.guideDriver!
            precondition(driver.agent == agent && driver.inputHooks != nil)
            // A settings change must not turn off filtering for a turn already in flight.
            await registry.unregister(point: .modelInput, id: "input-test")
            let probe = Probe()
            let receipt: WorkRPC.SteeringReceipt = { result in Task { @MainActor in probe.record(result) } }
            precondition(app.guideCurrentTurn("GUIDANCE_RAW", validate: { probe.allowed }, receipt: receipt))
            precondition(!app.guideCurrentTurn("GUIDANCE_RAW", receipt: receipt))
            probe.allowed = false
            try await wait { probe.receipts.count == 1 }
            precondition(probe.receipts[0] == false && driver.acceptedGuidance.isEmpty)
            precondition(driver.guideWithResult("GUIDANCE_DENIED", validate: { true }) { outcome in
                Task { @MainActor in probe.outcomes.append(outcome) }
            })
            try await wait { !probe.outcomes.isEmpty }
            precondition(probe.outcomes == [.blocked] && driver.acceptedGuidance.isEmpty)
            let rejected = agent == .codex ? ["GUIDANCE_DENIED", "GUIDANCE_EXPANDED", "GUIDANCE_TIMEOUT"] : ["GUIDANCE_DENIED"]
            for text in rejected {
                app.draft = text
                precondition(app.enqueueHome())
                let card = app.upNext.last!
                app.guide(card)
                try await wait { app.upNext.last?.declined == true }
                precondition(app.upNext.last?.id == card.id && driver.acceptedGuidance.isEmpty)
            }
            // The mobile endpoint waits for this same driver receipt before recording a user entry.
            precondition(app.guideCurrentTurn("GUIDANCE_RAW", receipt: receipt))
            try await wait { probe.receipts.count == 2 }
            precondition(probe.receipts[1] == true && driver.acceptedGuidance == ["GUIDANCE_FILTERED"])
            app.draft = "GUIDANCE_RAW"
            precondition(app.enqueueHome())
            app.draft = "unsent draft"
            app.guide(app.upNext.last!)
            try await wait { app.pending == nil }
            app.drainHome(app.chatID!)
            precondition(app.pending == nil && app.failed == nil && app.draft == "unsent draft")
            precondition(app.upNext.map(\.text) == rejected && driver.acceptedGuidance == ["GUIDANCE_FILTERED", "GUIDANCE_FILTERED"])
            precondition(app.activeChat?.entries.map(\.text) == ["GUIDANCE_RAW", "GUIDANCE_RAW", "GUIDANCE_OK"])
            print("PASS", agent.rawValue, "Home, mobile steering entry, immutable input hook, denial and retained drafts")
        }

        await registry.register(point: .modelInput, id: "input-test") { payload in
            var out = payload
            out.body = Data("filtered member message".utf8)
            return out
        }
        let rpc = WorkRPC(folder: root, prompt: "fixture")
        rpc.inputHooks = ModelInputHooks(.work, .codex)
        rpc.remoteOpen(replay: false, continuation: "thread")
        _ = rpc.nextPacket()
        func start(_ id: String) {
            rpc.accept(["method": "turn/started", "params": ["threadId": "thread", "turn": ["id": id]] as WorkRPC.Obj])
        }
        start("first")
        let probe = Probe()
        precondition(rpc.guide("stale") { value in Task { @MainActor in probe.record(value) } })
        start("second")
        try await wait { probe.receipts.count == 1 }
        precondition(probe.receipts[0] == false && rpc.nextPacket() == nil)
        // The native driver declines a redacted steer. The raw utterance must
        // never be retried as an unfiltered new turn by the voice client.
        precondition(rpc.guideWithResult("raw member message", validate: { true }) { outcome in
            Task { @MainActor in probe.outcomes.append(outcome) }
        })
        var packetID: Int?
        try await wait {
            packetID = rpc.nextPacket()?["id"] as? Int
            return packetID != nil
        }
        precondition(packetID != nil)
        rpc.accept(["id": packetID!, "error": ["code": -32000] as WorkRPC.Obj])
        try await wait { !probe.outcomes.isEmpty }
        precondition(probe.outcomes == [.blocked])
        print("PASS denied and transformed steering cannot trigger an automatic unfiltered voice retry")
        let stale = await rpc.control("thread", turn: "first", body: "stale")
        let sent = await rpc.control("thread", turn: "second", body: "raw member message")
        let packet = rpc.nextPacket()?["params"] as? WorkRPC.Obj
        precondition(!stale && sent && packet?["expectedTurnId"] as? String == "second")
        precondition((packet?["input"] as? [WorkRPC.Obj])?.first?["text"] as? String == "filtered member message")
        precondition(rpc.nextPacket() == nil)
        print("PASS steering rejected across native turn rollover, member input filtered before transport")
    }
}
