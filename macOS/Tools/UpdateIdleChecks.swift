import AppKit
import Foundation

/// No application entry point, network, SSH, real account, TCC request or installer.
@main @MainActor enum UpdateIdleChecks {
    typealias Packet = WorkBridge.Dict
    static var count = 0
    static func check(_ ok: Bool, _ description: String) {
        if !ok { print("FAIL", description); exit(1) }
        count += 1
    }

    static func main() async throws {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let expected = URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
        check(home.path == expected.path && home.path.contains("/OddotUpdateIdle."), "temporary home required")
        let app = OddotStore(dataFolder: home.appendingPathComponent("desktop"))
        let memory = MemoryStore(folder: home.appendingPathComponent("memory"))
        app.assistantLibrary = memory
        let updater = AppUpdater()
        let work = WorkSession()
        let tabs = WorkTabs.shared
        tabs.other = [work]
        func idle(_ label: String) {
            let why = updater.waitingReason(app)
            check(why == nil, "\(label) · \(why ?? "-")")
        }
        func blocked(_ label: String, _ set: (Bool) -> Void) {
            set(true)
            check(updater.waitingReason(app) != nil, label)
            set(false)
            idle("released " + label)
        }
        idle("initial")
        blocked("storage") { app.storageProblem = $0 }
        blocked("draft") { app.draft = $0 ? "unfinished" : "" }
        blocked("Work draft") { app.workDraft = $0 ? "unfinished" : "" }
        blocked("schedule draft") { app.planner.input = $0 ? "unfinished" : "" }
        blocked("task edit") { app.planner.draft = $0 ? TodoSchedule() : nil }
        blocked("draft approval") { app.workApproval = $0 ? "approval" : nil }
        blocked("memory transaction") { memory.dreamWriting = $0 }
        blocked("Dreaming") { app.firstRunning = $0 }
        blocked("settings") { app.showSettings = $0 }
        blocked("chat") { app.pending = $0 ? UUID() : nil }
        blocked("voice") { app.voice.active = $0 }
        blocked("scheduled chat") { app.planner.composing = $0 }
        blocked("deferred sync") { app.taskSyncPending = $0 }
        blocked("task sync") { app.syncingTasks = $0 }
        blocked("catalog staging") { OpenConnectorCatalogCache.shared.stagingID = $0 ? "fixture" : nil }
        blocked("package download") { OpenConnectorDeepLink.shared.downloading = $0 }
        blocked("speech install") { VoiceSettings.shared.installing = $0 }
        blocked("Work task in background") { work.active = $0 }
        blocked("Work attachment transfer") { work.pendingTransfers = $0 ? 1 : 0 }
        blocked("pending remote install") { work.remoteInstalling = $0 }
        blocked("inbound collaboration") { work.acceptingDelivery = $0 }
        blocked("active Work worker") { work.workers = $0 ? [UUID():WorkSession()] : [:] }
        blocked("collaborator") {
            let member = WorkSession()
            member.memoryApp = app
            member.active = true
            tabs.homeTeams = $0 ? [UUID():member] : [:]
        }
        app.draft = "unsent"
        app.parkLandingDraft()
        check(app.draft.isEmpty && updater.waitingReason(app) != nil, "hidden draft")
        app.openChat()
        check(app.draft == "unsent", "landing draft intact")
        app.draft = ""
        idle("landing draft sent")
        let planner = app.planner
        let schedule = TodoSchedule(prompt:"test")
        check(planner.commit([schedule]), "future timer persisted")
        idle("dormant timer")
        var running = schedule
        running.running = true
        check(planner.commit([running]) && updater.waitingReason(app) != nil, "running timer")
        check(planner.commit([]), "timer cleared")
        if !OddotEdition.isDeepSeek {
            // A bridge with no bound model simulates voice frames without a process.
            let phone = MobileGateway.shared
            _ = try phone.voice.start(["engine":"codex"], sid:"offline", deviceID:"fixture")
            check(updater.waitingReason(app) != nil, "mobile voice")
            phone.voice.stop()
            idle("mobile call ended")
        }
        let media = MediaQueueRuntime.shared
        media.fixtureDrain(home)
        check(updater.waitingReason(app) != nil && !media.fixtureHolding, "display never pauses media")
        check(updater.waitingReason(app, preparingUpdate:true) != nil && media.fixtureHolding, "pause next decoder")
        app.pending = UUID()
        check(updater.waitingReason(app, preparingUpdate:true) != nil && !media.fixtureHolding, "chat releases queue")
        app.pending = nil
        let waitingForMedia = Task { try await updater.waitForIdle(app, automatic:false) }
        try await Task.sleep(for:.milliseconds(50))
        check(media.fixtureHolding, "finishing current decoder")
        waitingForMedia.cancel()
        do { try await waitingForMedia.value; preconditionFailure("ignored cancellation") }
        catch is CancellationError { check(!media.fixtureHolding, "cancel releases queue") }
        media.yieldBetweenJobsForUpdate()
        media.fixtureFinish()
        check(media.fixtureHolding && !media.hasInFlightWork, "no next decoder during handoff")
        media.stop()
        check(!media.fixtureHolding, "stop releases media hold")
        try modelChoices(home)
        try await remoteCases()
        tabs.other = []
        idle("after remote fixtures")
        app.pending = UUID()
        let wait = Task { try await updater.waitForIdle(app, automatic: false) }
        try await Task.sleep(for: .milliseconds(50))
        check(updater.state == .waiting && updater.detail != nil, "waiting")
        app.pending = nil
        try await wait.value
        check(updater.detail == nil, "resumes when idle")
        updater.automatic = false
        do {
            try await updater.waitForIdle(app, automatic:true)
            preconditionFailure("did not honor opt out")
        } catch is CancellationError { count += 1 }
        print("PASS \(OddotEdition.current.rawValue) \(count) idle and remote handoff checks")
    }

    static func modelChoices(_ home: URL) throws {
        let base = ConversationConfiguration(.codex, .init(model:"old", effort:"", tier:""))
        let next = ConversationConfiguration(.codex, .init(model:"new", effort:"", tier:""))
        let first = ChatLog(entries:[Entry(user:true,text:"first")], configuration:base)
        let second = ChatLog(entries:[Entry(user:true,text:"second")], configuration:base)
        let app = OddotStore(dataFolder:home.appendingPathComponent("models"))
        app.desk.chats = [first, second]
        app.chatID = first.id
        app.chatInput.composerOptions = next.options
        app.chatID = second.id
        app.chatInput.composerOptions = next.options
        let ticket = UUID()
        let snapshot = try UpdateHandoff.capture(app, work:WorkSession(), ticket:ticket, build:9)
        let fresh = OddotStore(dataFolder:app.home)
        fresh.desk.chats = app.desk.chats
        _ = try UpdateHandoff.restore(fresh, work:WorkSession(), ticket:ticket)
        check(fresh.chatID == second.id && fresh.chatInput.options == base.options, "active Home model unchanged")
        check(fresh.chatInput.composerChoice == (OddotEdition.isDeepSeek ? nil : next), "next Home model")
        fresh.chatID = first.id
        check(fresh.chatInput.composerChoice == (OddotEdition.isDeepSeek ? nil : next), "parked model")
        var legacy = try JSONSerialization.jsonObject(with:Data(contentsOf:snapshot)) as! Packet
        legacy.removeValue(forKey:"homeModelChoices")
        let old = try JSONDecoder().decode(UpdateHandoff.self,from:JSONSerialization.data(withJSONObject:legacy))
        check(old.homeModelChoices == nil, "legacy snapshot")
        func dsh(_ model:String) -> ConversationConfiguration {
            ConversationConfiguration(.dsh, .init(model:model,effort:"",tier:""))
        }
        check(!dsh("two/model").canRestore(over:dsh("one/model"),remote:false), "DSH account boundary")
        check(dsh("one/model-v2").canRestore(over:dsh("one/model"),remote:false), "DSH same account")
        check(!next.canRestore(over:dsh("one/model"),remote:false), "provider boundary")
    }

    static func remoteCases() async throws {
        var host = RemoteServerProfile(id:UUID().uuidString)
        host.hostname = "fixture.invalid"
        host.label = "fixture"
        host.hostKeyFingerprint = "SHA256:" + String(repeating:"a", count:43)
        host.serverInstanceID = "A"
        check(RemoteHostStore.shared.save(host), "isolated profile")
        let session = WorkSession()
        check(session.selectHost(host,directory:"/work") === session, "pick remote")
        check(!session.blocksApplicationUpdate, "idle SSH tab does not block")
        let op = UUID()
        session.remoteSessionID = "session"
        session.remoteOperation = op.uuidString
        session.remoteHistory.session = "session"
        session.remoteCursor.bootstrap = op.uuidString
        session.remoteCursor.policy = WorkLaunch.digest([host.id,"/work",session.agent.rawValue,session.access.rawValue,""])
        session.lines = [WorkLine(mine:true,text:"test")]
        let nextModel = ConversationConfiguration(.codex, WorkOptions(model:"fixture-model",effort:"",tier:""))
        session.bindConfiguration(.init(.codex, session.options), preserving:nextModel)
        let start: [Packet] = [
            ["id":1,"result":Packet()],
            ["id":3,"result":["thread":["id":"thread"]]],
            ["id":4,"result":["turn":["id":"turn"]]],
            ["method":"turn/started","params":["threadId":"thread","turn":["id":"turn"]] as Packet]
        ]
        func driver(_ replay: Bool) -> WorkRPC {
            let value = WorkRPC(agent:.codex,folder:URL(fileURLWithPath:"/work"),prompt:"test")
            value.teamEnabled = false
            value.remoteOpen(replay:replay)
            return value
        }
        let rpc = driver(false)
        session.fixtureRemoteTurn(rpc,operation:op)
        check(session.blocksApplicationUpdate, "no turn ack")
        for event in start {
            while rpc.nextPacket() != nil {}
            rpc.accept(event)
            session.remoteCursor.sequence += 1
        }
        check(session.blocksApplicationUpdate, "pending network send")
        session.deliveredUpdateBinding = session.updateBinding(host)
        check(!session.blocksApplicationUpdate, "verified remote task can continue")
        let snapshot = try session.updateSnapshot()
        let restored = try JSONDecoder().decode(WorkSession.UpdateSnapshot.self,from:JSONEncoder().encode(snapshot))
        guard let receipt = restored.updateReceipt else { preconditionFailure("receipt missing") }
        let ordinary = try session.updateSnapshot(includeTabs:false)
        check(ordinary.updateReceipt == nil, "ordinary history cannot auto-resume")
        let fresh = WorkSession()
        try fresh.resumeUpdate(restored)
        check(!fresh.active && fresh.updateBinding(host) == receipt.binding, "restore dormant until startup ack")
        check(fresh.composerChoice == nextModel && fresh.options != nextModel.options, "preserve next-turn model")
        check(ordinary.current.nextModel == nil, "history does not retain draft model")
        host.serverInstanceID = "B"
        check(fresh.updateBinding(host) != receipt.binding, "daemon mismatch")
        host.serverInstanceID = "A"
        host.hostKeyFingerprint = "SHA256:" + String(repeating:"b", count:43)
        check(fresh.updateBinding(host) != receipt.binding, "pin mismatch")
        session.acceptingDelivery = true
        check(session.blocksApplicationUpdate, "collaboration blocks")
        session.acceptingDelivery = false
        session.draft = "new draft"
        check(session.blocksApplicationUpdate, "draft blocks")
        session.draft = ""
        session.remoteStopRequested = true
        check(session.blocksApplicationUpdate, "interrupt blocks")
        session.remoteStopRequested = false
        rpc.accept(["id":17,"method":"item/tool/requestUserInput","params":Packet()])
        check(session.blocksApplicationUpdate, "request blocks")
        while rpc.nextPacket() != nil {}
        check(session.blocksApplicationUpdate, "dequeued response still blocks")

        let identity:Packet = ["session_id":"session","operation_id":op.uuidString,"agent":"codex","cwd":"/work"]
        check(receipt.matches(identity,session:"session",operation:op.uuidString), "identity match")
        for name in identity.keys {
            var altered = identity
            altered[name] = "changed"
            check(!receipt.matches(altered,session:"session",operation:op.uuidString), "identity mismatch " + name)
        }
        let completed:Packet = ["method":"turn/completed","params":["threadId":"thread",
            "turn":["id":"turn","status":"completed","items":[["type":"agentMessage","text":"done"]]] as Packet] as Packet]
        let rows:[Packet] = (start + [completed]).enumerated().map { ["seq":$0.offset+1,"event":$0.element] }
        let transport = UpdateFixtureTransport.shared
        transport.identity = identity
        transport.rows = rows
        WorkTabs.shared.other = [fresh]
        WorkTabs.shared.resumeAfterApplicationUpdate()
        WorkTabs.shared.resumeAfterApplicationUpdate()
        check(fresh.active, "resume only after explicit startup acknowledgment")
        let deadline = ContinuousClock.now + .seconds(3)
        while fresh.active, ContinuousClock.now < deadline { try await Task.sleep(for:.milliseconds(10)) }
        check(!fresh.active && fresh.remoteOperation == nil && fresh.lines.last?.text == "done",
              "original remote operation completed through OTA")
        check(transport.lookups == 1 && transport.reads == [0,4], "one lookup, strict prefix then follow")
        check(fresh.lines.count == 2 && transport.sends == 0, "no launch, duplicated prompts or repeated output")
        let refused = WorkSession()
        try refused.resumeUpdate(restored)
        WorkTabs.shared.other = [refused]
        transport.identity["cwd"] = "/other"
        WorkTabs.shared.resumeAfterApplicationUpdate()
        let stop = ContinuousClock.now + .seconds(3)
        while refused.active, ContinuousClock.now < stop { try await Task.sleep(for:.milliseconds(10)) }
        check(!refused.active && refused.remoteOperation != nil && refused.remoteGaveUp,
              "identity mismatch parks receipt")
        check(transport.lookups == 2 && transport.reads == [0,4] && transport.sends == 0,
              "identity mismatch cannot fetch or write")
        let recovered = driver(true)
        try await receipt.restore(recovered,through:4) { cursor in
            ["journal_gap":false,"latest_seq":5,"events":Array(rows.dropFirst(cursor).prefix(3))]
        }
        check(!recovered.remoteFinished && recovered.nextPacket() == nil, "replay suppresses writes and ignores unseen rows")
        for startup in start.prefix(3) { recovered.accept(startup) }
        check(recovered.nextPacket() == nil, "duplicate ACK cannot submit twice")
        for method in ["initialize","initialized","thread/start","thread/resume","turn/start"] {
            check(!receipt.allows(["method":method]), "forbidden launch " + method)
        }
        check(receipt.allows(["id":33,"result":Packet()]), "new approval allowed")
        recovered.accept(completed)
        check(try recovered.result() == "done" && recovered.nextPacket() == nil, "continue once with no resend")
        for problem in ["gap","missing","empty","order","clipped","approval","turn","thread"] {
            let failed = driver(true)
            var invalid = rows
            switch problem {
            case "order": invalid[1]["seq"] = 3
            case "clipped": invalid[2]["truncated"] = true
            case "approval": invalid[2]["event"] = ["id":33,"method":"item/tool/requestUserInput"]
            case "turn": invalid[2]["event"] = ["id":4,"result":["turn":["id":"wrong"]]]
            case "thread": invalid[1]["event"] = ["id":3,"result":["thread":["id":"wrong"]]]
            case "empty": invalid = []
            default: break
            }
            do {
                try await receipt.restore(failed,through:4) { _ in
                    ["journal_gap":problem=="gap","latest_seq":problem=="missing" ? 3:5,"events":invalid]
                }
                preconditionFailure("accepted malformed replay " + problem)
            } catch {
                check(failed.nextPacket() == nil, "no sends on malformed replay " + problem)
            }
        }
    }
}

/// Fixtures replace the wire only. Work's production reconnect task, receipt
/// checks, event reader/writer, JSON-RPC driver and snapshot are unmodified.
@MainActor final class UpdateFixtureTransport {
    static let shared = UpdateFixtureTransport()
    typealias Object = WorkBridge.Dict
    var identity = Object()
    var rows = [Object]()
    var lookups = 0, reads = [Int](), sends = 0
    func ensureReady(_ profile: RemoteServerProfile) async throws -> RemoteServerProfile { profile }
    func list(_ profile: RemoteServerProfile) async throws -> [Object] {
        lookups += 1
        return [identity.merging(["verdict":"live"]) { old,_ in old }]
    }
    func eventsPage(_ profile:RemoteServerProfile, session:String, direction:String, afterSeq:Int,
                    limit:Int, budgetBytes:Int) async throws -> Object {
        precondition(direction == "after" && identity["session_id"] as? String == session)
        reads.append(afterSeq)
        var page = identity
        page["verdict"] = "live"
        page["journal_gap"] = false
        page["latest_seq"] = rows.count
        page["events"] = Array(rows.dropFirst(afterSeq))
        return page
    }
    func capabilities(_ id: String) -> Set<String> { [] }
    func closePeer(_ id: UUID) {}
    func launch(_ host:RemoteServerProfile, agent:WorkAgent, cwd:String, operationID:String, peer:[String:String]?,
                selection:WorkOptions?) async throws -> Object { preconditionFailure("unexpected relaunch") }
    func send(_ profile:RemoteServerProfile,session:String,message:Object) async throws { sends += 1 }
    func attachPeer(_ work:WorkSession, host:RemoteServerProfile) async throws -> [String:String]? {
        preconditionFailure("unexpected collaboration")
    }
    func stop(_ profile:RemoteServerProfile,session:String) async throws -> Object {
        preconditionFailure("unexpected stop")
    }
    func streamAgentEvents(_ host: RemoteServerProfile, session: String, afterSeq: Int) -> AsyncThrowingStream<Object,Error> {
        preconditionFailure("unexpected SSE")
    }
}
