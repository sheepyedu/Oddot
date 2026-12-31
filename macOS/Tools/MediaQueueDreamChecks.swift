import Combine
import CryptoKit
import Foundation
import SQLite3

/// Compile with Oddot/*.swift (excluding the desktop entry point) and
/// -D ODDOT_MEMORY_TEST. Stage the signed fixture, catalog and Python modules
/// beside the executable as in check-connectors.sh.
@main struct MediaQueueDreamChecks {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let then = Date(timeIntervalSince1970: 1_700_000_000.123)
    static func queue(_ root: URL) -> URL { root.appendingPathComponent("oddot/media-queue-v1.sqlite3") }

    static func sql(_ file: URL, _ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open(file.path, &handle) == SQLITE_OK else { throw MemoryTools.Issue.unavailable }
        sqlite3_busy_timeout(handle, 5000)
        var persist: Int32 = 1
        sqlite3_file_control(handle, "main", SQLITE_FCNTL_PERSIST_WAL, &persist)
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            fatalError(String(cString: sqlite3_errmsg(handle)))
        }
    }

    @MainActor static func eventually(line: UInt = #line, _ predicate: () -> Bool) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        preconditionFailure("Queue did not reach the expected state", line: line)
    }

    @MainActor final class DreamActivityProbe {
        var busy = true
        var checks = 0
        func isBusy() -> Bool {
            checks += 1
            return busy
        }
    }

    actor Decoder {
        var calls = 0, active = 0, peak = 0
        func run(_ root: URL) async throws {
            calls += 1
            active += 1
            peak = max(peak, active)
            defer { active -= 1 }
            try await Task.sleep(for: .milliseconds(15))
            try sql(queue(root), """
                BEGIN IMMEDIATE;
                UPDATE jobs SET status='done' WHERE job_id='\(calls)';
                INSERT INTO staged_results SELECT source,source_ref,pack,media_kind,message_time_ms,chat_title,sender,mine,
                    direct_key,scope_key,'hash','orchard \(calls)',1800000000000
                    FROM jobs WHERE job_id='\(calls)';
                INSERT OR REPLACE INTO meta VALUES ('last_result_at','1800000000000');
                COMMIT;
                """)
        }
    }

    static func config(_ root: URL, _ json: String) throws {
        try Data(json.utf8).write(to: root.appendingPathComponent("oddot/multimodal.json"), options: .atomic)
    }

    static func search(_ root: URL, _ source: String, _ query: String, offset: Int = 0) -> [MemoryTools.Object] {
        let tools = MemoryTools(root: root, includePrivate: true, sources: [source])
        let result = tools.invoke(["name": "database_search", "arguments": [
            "source": source, "query": query, "limit": 1, "offset": offset,
        ]])
        precondition(result["error"] == nil)
        return result["items"] as! [MemoryTools.Object]
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("feishu"), withIntermediateDirectories: true)
        let original = root.appendingPathComponent("feishu/messages.sqlite3")
        try sql(original, """
            CREATE TABLE account(uid TEXT);
            CREATE TABLE chats(id TEXT PRIMARY KEY,name TEXT,mode TEXT,active INTEGER,error TEXT);
            CREATE TABLE messages(id TEXT PRIMARY KEY,chat TEXT,ts INTEGER,mine INTEGER,sender TEXT,
                                  deleted INTEGER,kind TEXT,text TEXT);
            INSERT INTO account VALUES('self');
            INSERT INTO chats VALUES('a','Studio','p2p',1,NULL);
            INSERT INTO messages VALUES('m','a',1700000000123,1,'self',0,'image','original label');
            INSERT INTO messages VALUES('n','a',1700000001123,0,'other',0,'audio','second label');
            """)
        func read() throws -> [DreamEvidence] {
            let result = try DreamInputs.read(root: root, sources: ["feishu"], start: then, end: now)
            precondition(result.unavailable.isEmpty)
            return result.rows
        }
        let base = try read()
        precondition(base.count == 2 && !fm.fileExists(atPath: queue(root).path))
        let missing = try MediaQueueStore.committedResults(root: root, source: "feishu", start: then, end: now)
        precondition(missing.isEmpty && !MediaQueueStore.isMultimodalEnabled(source: "feishu", root: root))
        _ = try MediaQueueStore.commitStagedBatch(root: root, now: now)
        for (path, mode) in [(queue(root).path, 0o600), (queue(root).deletingLastPathComponent().path, 0o700)] {
            let attributes = try fm.attributesOfItem(atPath: path)
            precondition(attributes[.posixPermissions] as? Int == mode)
        }
        try config(root, #"{"version":1,"sources":{"feishu":1}}"#)
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "feishu", root: root))
        try config(root, #"{"version":1,"sources":{"feishu":true}}"#)
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "feishu@2", root: root))
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "account-feishu-2", root: root))
        try config(root, #"{"version":1,"sources":{"feishu@2":true}}"#)
        precondition(MediaQueueStore.grants(["account-feishu-2","feishu","feishu@2"], root: root) == ["account-feishu-2"])
        let on = #"{"version":1,"sources":{"feishu":true,"feishu@2":true,"account-feishu-2":false,"wechat":true}}"#
        try config(root, on)
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "feishu@2", root: root))
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "account-feishu-3", root: root))
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "account-feishu-2", root: root))
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "feishu-workspace", root: root))
        print("PASS absent store, private modes, malformed config and exact account overrides")

        let app = OddotStore(dataFolder: root.appendingPathComponent("desktop"))
        let memory = MemoryStore(folder: root.appendingPathComponent("memory"))
        let snapshot = DreamInputSnapshot(app, memory)
        var fixture = ConnectorInfo("feishu", "Feishu", "Feishu", "", "")
        fixture.connected = true
        fixture.lastSync = then
        let before = DreamImports([fixture], root: root)
        let authorization = DreamSetup.fingerprint(["feishu"], root: root)
        try sql(queue(root), """
            INSERT INTO jobs(job_id,source,source_ref,pack,media_kind,locator_json,message_time_ms,chat_title,
                             mine,direct_key,scope_key,enqueued_at) VALUES
            ('1','feishu','m','ocr','image','{}',1700000000123,'Studio',1,'person','a',1799999999000),
            ('2','feishu','n','transcribe','audio','{}',1700000001123,'Studio',0,'person','a',1799999999001);
            """)
        let decoder = Decoder()
        let activity = DreamActivityProbe()
        var updates = [Int]()
        let observer = NotificationCenter.default.publisher(for: .init("oddot.mediaQueue.updated")).sink { _ in
            let counts = MediaQueueStore.queueCounts(root: root)
            updates.append(counts.values.reduce(0) { $0 + $1.pending })
        }
        defer { observer.cancel() }
        let runtime = MediaQueueRuntime(clock: { now }, busy: { activity.isBusy() },
                                        runner: { try await decoder.run($0) })
        defer { runtime.stop() }
        runtime.start(root: root)
        for _ in 0..<12 { NotificationCenter.default.post(name: .init("oddot.mediaQueue.kick"), object: nil) }
        try await eventually { updates.count >= 2 && activity.checks > 0 }
        let peak = await decoder.peak, calls = await decoder.calls
        precondition(peak == 1 && calls == 2 && updates == [1, 0])
        let staged = try read()
        precondition(staged.map(DreamStamp.signature) == base.map(DreamStamp.signature))
        let initial = try DreamInputs.joined(root: root, sources: ["feishu"], start: then, end: now, project: root)
        precondition(initial.rows.map(DreamStamp.signature) == base.map(DreamStamp.signature))
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == nil)
        precondition(DreamImports([fixture], root: root).revisions == before.revisions)
        precondition(DreamSetup.fingerprint(["feishu"], root: root) == authorization)
        precondition(search(root, "feishu", "orchard").isEmpty)
        try snapshot.check()
        print("PASS single drain under repeated kicks, smooth counts and invisible staged results while Dreaming")

        activity.busy = false
        NotificationCenter.default.post(name: .init("oddot.multimodal.changed"), object: nil)
        try await eventually { updates.count == 3 }
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "1")
        runtime.stop()
        let empty = try MediaQueueStore.commitStagedBatch(root: root, now: now.addingTimeInterval(5))
        precondition(empty.count == 0 && empty.batchID == 1)
        let after = DreamImports([fixture], root: root)
        precondition(after.revisions["feishu"] == before.revisions["feishu"]! + "|mm:1")
        var ledger = DreamHistory()
        precondition(after.changes(since: ledger) == ["feishu"])
        after.record(in: &ledger, missing: [])
        precondition(DreamImports([fixture], root: root).changes(since: ledger).isEmpty)
        for row in base { ledger.seen[row.ref] = ledger.stamp(for: row) }
        let full = try read()
        let joined = try DreamInputs.joined(root: root, sources: ["feishu"], start: then, end: now, project: root)
        precondition(joined.rows.map(DreamStamp.signature) == full.map(DreamStamp.signature))
        let additions = full.filter { ledger.isNew($0) }
        let ref = DreamInputs.reference("feishu", "media:m:ocr")
        precondition(full.count == 4 && additions.count == 2)
        precondition(additions[0].date == then && additions[0].ref == ref && ref != base[0].ref)
        precondition(additions[0].mine == true && additions[0].directKey == "person" && additions[0].text == "orchard 1")
        let today = try DreamInputs.read(root: root, sources: ["feishu"], start: now.addingTimeInterval(-86400), end: now)
        precondition(today.rows.isEmpty)
        let history = try DreamInputs.imported(root: root, sessions: nil, sources: ["feishu"], before: now, history: ledger)
        precondition(history.rows.map(\.ref) == additions.map(\.ref))
        precondition(search(root, "feishu", "orchard", offset: 1).first?["ref"] as? String == ref)
        let page = (0..<4).flatMap { search(root, "feishu", "Studio", offset: $0) }
        precondition(Set(page.compactMap { $0["ref"] as? String }) == Set(full.map(\.ref)))
        let refs = try MediaQueueStore.committedResults(root: root, source: "feishu", start: then, end: now, referencesOnly: true)
        precondition(refs.count == 2 && refs.allSatisfy { $0.extractedText.isEmpty && $0.chatTitle.isEmpty && $0.mine == nil })
        let firstPass = try DreamInputs.read(root: root, sources: ["feishu"], start: then, end: now, referencesOnly: true)
        precondition(Set(firstPass.rows.map(\.ref)) == Set(full.map(\.ref)) && firstPass.rows.allSatisfy { $0.text.isEmpty })
        let boundary = try MediaQueueStore.committedResults(root: root, source: "feishu", start: then,
                                                           end: Date(timeIntervalSince1970: 1_700_000_001.123))
        precondition(boundary.map(\.sourceRef) == ["m"])
        try config(root, #"{"version":1,"sources":{"feishu":true},"limitedPacks":{"feishu":["ocr"]}}"#)
        let limited = try read()
        precondition(limited.contains { $0.ref == ref } && !limited.contains { $0.text == "orchard 2" })
        precondition(search(root, "feishu", "orchard 2").isEmpty)
        try config(root, on)
        try sql(original, "ALTER TABLE messages ADD COLUMN updated INTEGER; UPDATE messages SET updated=ts")
        try sql(queue(root), #"UPDATE jobs SET locator_json='{"revision":1700000000123}' WHERE job_id='1'"#)
        precondition(search(root, "feishu", "orchard 1").count == 1)
        try sql(original, "UPDATE messages SET updated=updated+1 WHERE id='m'")
        precondition(search(root, "feishu", "orchard 1").isEmpty)
        let edited = try read()
        precondition(!edited.contains { $0.ref == ref })
        try sql(original, "UPDATE messages SET updated=ts")
        print("PASS limited-pack access and edited attachment revisions in Dreaming and search")
        try sql(queue(root), """
            INSERT INTO staged_results SELECT source,source_ref,pack,media_kind,message_time_ms,chat_title,sender,mine,
                direct_key,scope_key,'new',printf('%02000d',0)||'watermelon',1800000000001 FROM jobs WHERE job_id='1';
            """)
        let unchanged = try read()
        precondition(unchanged.map(DreamStamp.signature) == full.map(DreamStamp.signature))
        precondition(search(root, "feishu", "watermelon").isEmpty && search(root, "feishu", "orchard 1").count == 1)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "1")
        let replaced = try MediaQueueStore.commitStagedBatch(root: root, now: now)
        precondition(replaced.batchID == 2 && replaced.count == 1)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "2")
        precondition(search(root, "feishu", "orchard 1").isEmpty && search(root, "feishu", "watermelon").count == 1)
        let bounded = try MediaQueueStore.committedResults(root: root, source: "feishu", start: then, end: now,
                                                          matching: "watermelon", limit: 1)
        precondition(bounded.count == 1 && bounded[0].extractedText.count <= 280 && bounded[0].extractedText.contains("watermelon"))
        // A page of revoked hits must not push the newest *authorized* hit
        // beyond the query budget. Exercise a full validation window.
        try sql(queue(root), """
            WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM n WHERE x<150)
            INSERT INTO results(source,source_ref,pack,media_kind,message_time_ms,scope_key,content_hash,extracted_text,created_at,
                                committed_batch_id,committed_at)
            SELECT 'feishu','revoked'||x,'ocr','image',1700000002123+x,'a','h','watermelon',1800000000000,2,1800000000000 FROM n;
            """)
        precondition(search(root, "feishu", "watermelon").first?["ref"] as? String == ref)
        try config(root, #"{"version":1,"sources":{"feishu":false}}"#)
        precondition(DreamSetup.fingerprint(["feishu"], root: root) != authorization)
        let off = try read()
        precondition(off.map(DreamStamp.signature) == base.map(DreamStamp.signature))
        precondition(search(root, "feishu", "orchard").isEmpty && DreamImports([fixture], root: root).revisions == before.revisions)
        try config(root, on)
        try sql(original, "UPDATE chats SET active=0")
        let revoked = try read()
        precondition(revoked.isEmpty && search(root, "feishu", "orchard").isEmpty)
        print("PASS one idle watermark, additive historical evidence, immutable originals, paged search and revocation")

        let second = now.timeIntervalSince1970
        var state = MediaQueueStore.State()
        state.pending = 1
        state.staged = 49
        state.lastResult = second - 89
        precondition(state.delay(at: now) == 1 && state.delay(at: now.addingTimeInterval(1)) == 0)
        state.staged = 50
        state.lastBatch = second - 29
        state.lastResult = second
        precondition(state.delay(at: now) == 1 && state.delay(at: now.addingTimeInterval(1)) == 0)
        state.processing = 1
        state.pending = 0
        precondition(state.delay(at: now) == 1)
        state.processing = 0
        precondition(state.delay(at: now) == 0)
        runtime.start(root: root)
        NotificationCenter.default.post(name: .init("oddot.mediaQueue.clearSource"), object: nil, userInfo: ["source": "feishu"])
        try await eventually { MediaQueueStore.queueCounts(root: root).isEmpty }
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "3")
        runtime.stop()
        print("PASS 90-second quiet window, 50-item/30-second cap, active lease and source clear notification")

        let fixtures = Bundle.main.executableURL!.deletingLastPathComponent()
        try await resumedBatchChecks(root: root.appendingPathComponent("backlog"))
        try await usageChecks(root: root.appendingPathComponent("usage"))
        try await lifecycle(root: root.appendingPathComponent("lifecycle"))
        try await accountChecks(root: root.appendingPathComponent("account"), original: original)
        try extraChecks(root: root, catalog: fixtures.appendingPathComponent("catalog"))
        try config(root, on)
        try snapshotChecks(root: root, package: fixtures.appendingPathComponent("Oddot-WeChat.zip"))
        if CommandLine.arguments.contains("--test-bundled-runner") {
            try await bundledRunner(root: root.appendingPathComponent("runner"))
        }

        let unsafe = root.appendingPathComponent("unsafe")
        try fm.createDirectory(at: unsafe, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: unsafe.appendingPathComponent("oddot"), withDestinationURL: queue(root).deletingLastPathComponent())
        precondition(!MediaQueueStore.isMultimodalEnabled(source: "wechat", root: unsafe))
        precondition((try? MediaQueueStore.clearSource(root: unsafe, source: "wechat-export")) == nil)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "wechat-export") != nil)
        let other = root.appendingPathComponent("other")
        try fm.createDirectory(at: other.appendingPathComponent("oddot"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: queue(other), withDestinationURL: queue(root))
        precondition((try? MediaQueueStore.clearSource(root: other, source: "wechat-export")) == nil)
        precondition(MediaQueueStore.committedWatermark(root: other, source: "wechat-export") == nil)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "wechat-export") != nil)
        print("PASS redirected store rejected")
    }

    @MainActor static func resumedBatchChecks(root: URL) async throws {
        _ = try MediaQueueStore.commitStagedBatch(root: root)
        try config(root, #"{"version":1,"sources":{"feishu":true}}"#)
        try sql(queue(root), """
            WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM n WHERE x<43)
            INSERT INTO staged_results(source,source_ref,pack,media_kind,message_time_ms,content_hash,extracted_text,created_at)
            SELECT 'feishu','old'||x,'ocr','image',1700000000123+x,'h','test',
                   CASE WHEN x=1 THEN 1799999910000 ELSE 1800000000000 END FROM n;
            INSERT INTO meta(key,value) VALUES('last_result_at','1800000000000');
            INSERT INTO jobs(job_id,source,source_ref,pack,media_kind,locator_json,message_time_ms,enqueued_at,retry_at)
            VALUES ('wait','feishu','pending','ocr','image','{}',1700000000123,1,1800000300);
            """)
        let state = try MediaQueueStore.state(root: root)
        precondition(state.staged == 43 && state.pending == 1)
        precondition(state.delay(at: now.addingTimeInterval(-1)) == 1 && state.delay(at: now) == 0)
        let activity = DreamActivityProbe()
        let runtime = MediaQueueRuntime(clock: { now }, busy: { activity.isBusy() },
                                        runner: { _ in preconditionFailure("premature retry") })
        defer { runtime.stop() }
        runtime.start(root: root)
        try await eventually { activity.checks > 0 }
        let held = try MediaQueueStore.state(root: root)
        precondition(held.staged == 43)
        activity.busy = false
        // No app activation or manual kick. The busy retry must wake on its own.
        for _ in 0..<160 {
            if MediaQueueStore.committedWatermark(root: root, source: "feishu") == "1" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let published = try MediaQueueStore.state(root: root)
        precondition(published.staged == 0 && published.pending == 1 && published.lastBatch == now.timeIntervalSince1970)
        print("PASS 43 restored drafts: oldest-result deadline, busy hold and automatic wake")
    }

    @MainActor static func usageChecks(root: URL) async throws {
        _ = try MediaQueueStore.commitStagedBatch(root: root)
        try config(root, #"{"version":1,"sources":{"feishu":true}}"#)
        try ConnectorTiming.save(["feishu": ConnectorTiming(enabled: false)], root: root)
        try sql(queue(root), """
            INSERT INTO jobs(job_id,source,source_ref,pack,media_kind,locator_json,message_time_ms,enqueued_at)
            VALUES ('1','feishu','m','ocr','image','{}',1700000000123,1799999999000);
            INSERT INTO staged_results(source,source_ref,pack,media_kind,message_time_ms,content_hash,extracted_text,created_at)
            VALUES ('feishu','old','ocr','image',1700000000123,'h','discarded',1800000000000);
            """)
        let discarded = try MediaQueueStore.commitStagedBatch(root: root)
        let state = try MediaQueueStore.state(root: root)
        precondition(discarded.count == 0 && state.staged == 0)
        let decoder = Decoder()
        let runtime = MediaQueueRuntime(clock: { now }, busy: { false }, runner: { try await decoder.run($0) })
        defer { runtime.stop() }
        runtime.start(root: root)
        try await Task.sleep(for: .milliseconds(150))
        let calls = await decoder.calls
        precondition(calls == 0 && MediaQueueStore.committedWatermark(root: root, source: "feishu") == nil)
        try ConnectorTiming.save(["feishu": ConnectorTiming(enabled: true)], root: root)
        NotificationCenter.default.post(name: .init("oddot.mediaQueue.usageChanged"), object: nil,
                                        userInfo: ["source": "feishu", "enabled": true])
        try await eventually { MediaQueueStore.committedWatermark(root: root, source: "feishu") == "1" }
        let resumed = await decoder.calls
        precondition(resumed == 1)
        runtime.stop()
        let next = root.appendingPathComponent("retry")
        _ = try MediaQueueStore.commitStagedBatch(root: next)
        try config(next, #"{"version":1,"sources":{"feishu":true,"feishu-workspace":true}}"#)
        try ConnectorTiming.save(["feishu-workspace": ConnectorTiming(enabled: false)], root: next)
        try sql(queue(next), """
            INSERT INTO jobs(job_id,source,source_ref,pack,media_kind,locator_json,message_time_ms,enqueued_at,retry_at)
            VALUES ('blocked','feishu-workspace','x','ocr','image','{}',1700000000123,1,0),
                   ('1','feishu','m','ocr','image','{}',1700000000123,2,\(Int(Date().timeIntervalSince1970)+1));
            """)
        let retryDecoder = Decoder()
        let retrier = MediaQueueRuntime(busy: { false }, runner: { try await retryDecoder.run($0) })
        defer { retrier.stop() }
        retrier.start(root: next)
        try await eventually { MediaQueueStore.queueCounts(root: next)["ocr"]?.done == 1 }
        let retries = await retryDecoder.calls
        precondition(retries == 1 && MediaQueueStore.queueCounts(root: next)["ocr"]?.pending == 1)
        print("PASS Feishu usage switch fences disabled drafts, resumes on consent and preserves other retries")
    }

    @MainActor static func accountChecks(root: URL, original: URL) async throws {
        let slot = ConnectorAccount("account-feishu-2")!
        let folder = slot.directory(root).appendingPathComponent("feishu")
        let file = folder.appendingPathComponent("messages.sqlite3")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: original, to: file)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("settings.json"))
        try sql(file, "UPDATE chats SET active=1; UPDATE messages SET kind='post' WHERE id='m'")
        _ = try MediaQueueStore.commitStagedBatch(root: root)
        try config(root, #"{"version":1,"sources":{"feishu":true}}"#)
        try sql(queue(root), """
            INSERT INTO staged_results(source,source_ref,pack,media_kind,message_time_ms,scope_key,content_hash,extracted_text,created_at)
            VALUES ('account-feishu-2','m:img:1','ocr','image',1700000000123,'a','h','cranberry',1800000000000);
            """)
        _ = try MediaQueueStore.commitStagedBatch(root: root)
        precondition(search(root, slot.id, "cranberry").isEmpty)
        try config(root, #"{"version":1,"sources":{"feishu@2":true}}"#)
        let items = try MediaQueueStore.committedResults(root: root, source: "feishu@2", start: then, end: now)
        precondition(items.map(\.sourceRef) == ["m:img:1"] && search(root, slot.id, "cranberry").count == 1)
        let app = OddotStore(dataFolder: root.appendingPathComponent("desktop"))
        let library = MemoryStore(folder: root.appendingPathComponent("memory"))
        var clock = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 10))!
        var history = DreamHistory()
        history.initialStart = clock.addingTimeInterval(-3600)
        history.cursor = clock
        history.deltaModeEnabled = true
        try history.save(app.home)
        var calls = 0
        let engine = DreamingEngine(clock: { clock }, sources: { [slot.id] }, sourceRoot: root, answer: { _ in
            calls += 1
            try config(root, #"{"version":1,"sources":{"feishu":true,"account-feishu-2":false}}"#)
            return #"{"summary":"ok","edits":[]}"#
        })
        var fixture = slot.info!
        fixture.connected = true
        fixture.lastSync = then
        let runtime = DreamRuntime(engine: engine)
        clock = history.nextTrigger!
        do {
            try await runtime.advance(to: clock, app: app, library: library, imports: DreamImports([fixture], root: root))
            preconditionFailure("Revoked grant was accepted")
        } catch {
            precondition(calls == 1 && !runtime.history.seen.keys.contains(DreamInputs.reference(slot.id, "media:m:img:1:ocr")))
        }
        try MediaQueueStore.clearSource(root: root, source: "feishu@2")
        precondition(MediaQueueStore.committedWatermark(root: root, source: slot.id) == "2")
        print("PASS independent secondary consent, post image parent, canonical watermark and live Dreaming grant revalidation")
    }

    @MainActor static func lifecycle(root: URL) async throws {
        _ = try MediaQueueStore.commitStagedBatch(root: root)
        let on = #"{"version":1,"sources":{"feishu":true}}"#
        let off = #"{"version":1,"sources":{"feishu":false}}"#
        try config(root, on)
        try sql(queue(root), """
            INSERT INTO jobs(job_id,source,source_ref,pack,media_kind,locator_json,message_time_ms,enqueued_at)
            VALUES('job','feishu','sample','ocr','image','{}',1700000000123,1800000000000);
            """)
        let probe = DreamActivityProbe()
        let runtime = MediaQueueRuntime(busy: { false }) { path in
            await MainActor.run { probe.busy = false }
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            // Deliberately finish late, like a child that ignored termination.
            try sql(queue(path), """
                INSERT INTO staged_results(source,source_ref,pack,media_kind,message_time_ms,content_hash,extracted_text,created_at)
                    VALUES('feishu','sample','ocr','image',1700000000123,'h','stale',1800000000000);
                """)
        }
        defer { runtime.stop() }
        var updates = 0
        let observer = NotificationCenter.default.publisher(for: .init("oddot.mediaQueue.updated")).sink { _ in updates += 1 }
        defer { observer.cancel() }
        runtime.start(root: root)
        try await eventually { !probe.busy }
        try config(root, off)
        NotificationCenter.default.post(name: .init("oddot.multimodal.changed"), object: nil,
                                        userInfo: ["source": "feishu", "enabled": false])
        try await eventually { updates > 0 }
        let state = try MediaQueueStore.state(root: root)
        precondition(state.staged == 0 && state.pending == 0)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == nil)
        try sql(queue(root), """
            UPDATE jobs SET status='done';
            INSERT INTO results(source,source_ref,pack,media_kind,message_time_ms,content_hash,extracted_text,created_at,
                                committed_batch_id,committed_at)
                VALUES('feishu','new','ocr','image',1700000000123,'h','preserved',1800000000000,12,1800000000000);
            """)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "b12:c1")
        // Re-enable before the cancelled runner returns. The retirement must
        // discard its draft without clearing unrelated published rows.
        try sql(queue(root), "UPDATE jobs SET status='pending'")
        let previous = updates
        probe.busy = true
        try config(root, on)
        NotificationCenter.default.post(name: .init("oddot.multimodal.changed"), object: nil)
        try await eventually { !probe.busy }
        try config(root, off)
        NotificationCenter.default.post(name: .init("oddot.multimodal.changed"), object: nil)
        try config(root, on)
        NotificationCenter.default.post(name: .init("oddot.multimodal.changed"), object: nil)
        try await eventually { updates > previous }
        let retired = try MediaQueueStore.state(root: root)
        precondition(retired.staged == 0 && retired.pending == 0)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "b12:c1")
        try sql(queue(root), "UPDATE jobs SET status='done'")
        try config(root, off)
        var lock: OpaquePointer?
        precondition(sqlite3_open(queue(root).path, &lock) == SQLITE_OK)
        defer { sqlite3_close(lock) }
        // Wait for the previous drain to release its short writer transaction
        // before simulating contention. The clear must still be blocked below.
        precondition(sqlite3_busy_timeout(lock, 5000) == SQLITE_OK)
        precondition(sqlite3_exec(lock, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        NotificationCenter.default.post(name: .init("oddot.mediaQueue.clearSource"), object: nil, userInfo: ["source": "feishu"])
        try await Task.sleep(for: .milliseconds(100))
        try config(root, on)
        NotificationCenter.default.post(name: .init("oddot.multimodal.changed"), object: nil,
                                        userInfo: ["source": "feishu", "enabled": true])
        precondition(sqlite3_exec(lock, "COMMIT", nil, nil, nil) == SQLITE_OK)
        try await Task.sleep(for: .milliseconds(200))
        precondition(MediaQueueStore.queueCounts(root: root)["ocr"]?.done == 1)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "b12:c1")
        print("PASS late decoder fenced on opt-out and blocked disconnect superseded by reconnection")
    }

    static func extraChecks(root: URL, catalog: URL) throws {
        let export = ExtraSource.info("wechat-export")!, workspace = ExtraSource.info("feishu-workspace")!
        func receipt(_ source: ExtraSource, _ scope: WeChatImportScope? = nil) throws {
            let value = ExtraSource.Receipt(scope: "fixture", count: 5, date: now, wechatScope: scope)
            try JSONEncoder().encode(value).write(to: source.file(root, "receipt.json"))
        }
        for source in [export, workspace] {
            let data = try Data(contentsOf: catalog.appendingPathComponent(source.id + ".json"))
            // Include previously installed definitions even in a standalone
            // binary that has no edition catalog bundled in its resources.
            try FileManager.default.createDirectory(at: source.location(root), withIntermediateDirectories: true)
            try data.write(to: source.file(root, "definition.json"))
            precondition(source.installed(root))
            try receipt(source)
            try sql(source.file(root, "snapshot.sqlite3"), """
                CREATE TABLE events(id TEXT PRIMARY KEY,ts INTEGER,mine INTEGER,title TEXT,body TEXT);
                INSERT INTO events VALUES('doc',1700000000123,1,'Studio','label'),
                    ('x',1700000000123,1,'Studio','label'),('y',1700000000124,1,'Studio','label'),
                    ('z',1700000000125,1,'Studio','label'),('w',1700000000126,1,'Studio','label');
                """)
        }
        try config(root, #"{"version":1,"sources":{"feishu-workspace":true,"wechat-export":true}}"#)
        try sql(queue(root), """
            INSERT INTO results(source,source_ref,pack,media_kind,message_time_ms,scope_key,content_hash,extracted_text,created_at)
            VALUES ('feishu-workspace','doc:part:2:attachment:0','ocr','image',1700000000123,'','h','obsolete',1800000000000);
            INSERT INTO staged_results(source,source_ref,pack,media_kind,message_time_ms,scope_key,content_hash,extracted_text,created_at)
            VALUES ('feishu-workspace','doc:part:2:attachment:0','ocr','image',1700000000123,'','h','nectarine',1800000000000),
                   ('wechat-export','x','ocr','image',1700000000123,'direct:id:wxid_blocked','h','persimmon',1800000000000),
                   ('wechat-export','y','ocr','image',1700000000124,'id:wxid_blocked','h','persimmon',1800000000000),
                   ('wechat-export','z:attachment:1','ocr','image',1700000000125,'group:id:wxid_team','h','coconut',1800000000000);
            INSERT INTO results(source,source_ref,pack,media_kind,message_time_ms,scope_key,content_hash,extracted_text,created_at)
            VALUES ('wechat-export','w','ocr','image',1700000000126,'direct:name:Ada','h','mango',1800000000000);
            """)
        func results(_ source: String, _ scope: WeChatImportScope? = nil) throws -> [String] {
            try MediaQueueStore.committedResults(root: root, source: source, start: then, end: now,
                                                 wechatScope: scope).map(\.extractedText)
        }
        func check(_ source: String, _ term: String, present: Bool) throws {
            let input = try DreamInputs.read(root: root, sources: [source], start: then, end: now)
            precondition(input.rows.contains { $0.text.contains(term) } == present)
            precondition(!search(root, source, term).isEmpty == present)
        }
        try check(export.id, "mango", present: false)
        try check(workspace.id, "nectarine", present: false)
        let committed = try MediaQueueStore.commitStagedBatch(root: root, now: now)
        precondition(committed.batchID == 3 && committed.count == 5)
        for id in [workspace.id, export.id] {
            precondition(MediaQueueStore.committedWatermark(root: root, source: id) == "1")
        }
        try check(workspace.id, "nectarine", present: true)
        try check(export.id, "mango", present: true)
        let all = try results(export.id)
        precondition(all == ["persimmon","persimmon","coconut","mango"])
        for peer in ["wxid_blocked", "id:wxid_blocked", "direct:id:wxid_blocked"] {
            let denied = WeChatImportScope(mode: .deny, peers: [peer])
            try receipt(export, denied)
            let accepted = try results(export.id)
            precondition(accepted == ["coconut","mango"])
            try check(export.id, "persimmon", present: false)
        }
        try receipt(export, .init(group: false))
        try check(export.id, "coconut", present: false)
        let allowed = try results(export.id, .init(mode: .allow, peers: ["name:Ada"]))
        precondition(allowed == ["mango"])
        try sql(export.file(root, "snapshot.sqlite3"), "DELETE FROM events WHERE id='w'")
        try check(export.id, "mango", present: false)
        try Data("failed".utf8).write(to: workspace.file(root, "failure"))
        try check(workspace.id, "nectarine", present: false)
        try FileManager.default.removeItem(at: workspace.file(root, "failure"))
        try sql(workspace.file(root, "snapshot.sqlite3"), "DELETE FROM events WHERE id='doc'")
        try check(workspace.id, "nectarine", present: false)
        try MediaQueueStore.clearSource(root: root, source: workspace.id)
        precondition(MediaQueueStore.committedWatermark(root: root, source: workspace.id) == "2")
        precondition(MediaQueueStore.committedWatermark(root: root, source: export.id) == "1")
        print("PASS signed export and workspace parents, normalized denylist, exact chat types, legacy drafts and isolated generations")
    }

    // Optional integration check from macOS/ with a staged Connector runtime.
    // Use a local text attachment so no account, network or model is needed.
    @MainActor static func bundledRunner(root: URL) async throws {
        let fm = FileManager.default
        let packs = root.appendingPathComponent("oddot/media-v1")
        try fm.createDirectory(at: packs, withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "../connectors/open-platform/media/document.json"),
                        to: packs.appendingPathComponent("document.json"))
        try config(root, #"{"version":1,"sources":{"wechat":true}}"#)
        let table = "Msg_" + DreamInputs.hex(Insecure.MD5.hash(data: Data("peer".utf8)))
        let base = root.appendingPathComponent("wechat/snapshot")
        let media = base.appendingPathComponent("media/" + table)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        try fm.createDirectory(at: base.appendingPathComponent("message"), withIntermediateDirectories: true)
        try sql(base.appendingPathComponent("message/message_0.db"), """
            CREATE TABLE \(table)(local_id,server_id,create_time,local_type);
            INSERT INTO \(table) VALUES(1,42,1700000001,49);
            """)
        try Data("blueberry receipt".utf8).write(to: media.appendingPathComponent("42.txt"))
        let locator = WeChatMediaJob.Locator(base: absolute(base), shard: "message_0.db", table: table,
                                            peer: "peer", server: 42, local: 1, time: 1_700_000_001, local_type: 49)
        let job = WeChatMediaJob(sourceRef: table + ":s42", pack: "document", mediaKind: "file",
                                 locator: locator, chatTitle: "Studio", sender: "Ada", mine: false, directKey: nil)
        let runtime = MediaQueueRuntime(busy: { false })
        var visibleCounts = [Int]()
        let observer = NotificationCenter.default.publisher(for: .init("oddot.mediaQueue.updated")).sink { _ in
            visibleCounts.append(MediaQueueStore.queueCounts(root: root)["document"]?.done ?? -1)
        }
        defer { observer.cancel() }
        defer { runtime.stop() }
        runtime.start(root: root)
        try MediaQueueStore.enqueueWeChatMedia(root: root, jobs: [job, job])
        try await eventually { visibleCounts.count >= 2 }
        precondition(visibleCounts == [1, 1])
        precondition(MediaQueueStore.committedWatermark(root: root, source: "wechat") == "1")
        precondition(MediaQueueStore.queueCounts(root: root)["document"]?.done == 1)
        precondition(MediaQueueStore.cachedText(root: root, source: "wechat", sourceRef: job.sourceRef) == "blueberry receipt")
        print("PASS bundled Python drain, deduplicated locator, real document extraction and idle publication")
    }

    static func absolute(_ folder: URL) -> String {
        let path = realpath(folder.path, nil)!
        defer { free(path) }
        return String(cString: path)
    }

    static func snapshotChecks(root: URL, package: URL) throws {
        try WeChatPackage(package).install(root: root)
        let fm = FileManager.default
        let snapshot = root.appendingPathComponent("wechat/snapshot")
        for folder in ["contact", "message"] {
            try fm.createDirectory(at: snapshot.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let table = "Msg_" + DreamInputs.hex(Insecure.MD5.hash(data: Data("peer".utf8)))
        let key = table + ":s42"
        try sql(snapshot.appendingPathComponent("contact/contact.db"), """
            CREATE TABLE contact(username,remark,nick_name,delete_flag,verify_flag);
            INSERT INTO contact VALUES('peer','Ada','',0,0);
            """)
        try sql(snapshot.appendingPathComponent("message/message_0.db"), """
            CREATE TABLE Name2Id(user_name,is_session);
            INSERT INTO Name2Id VALUES('peer',1);
            CREATE TABLE \(table)(local_id,server_id,create_time,real_sender_id,message_content,local_type);
            INSERT INTO \(table) VALUES(1,42,1700000001,1,'<msg><img caption="apricot" aeskey="SECRET"/></msg>',3);
            """)
        try WeChatSnapshot.configure(root, enabled: true)
        _ = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(MediaQueueStore.queueCounts(root: root)["ocr"] == nil)
        let packs = root.appendingPathComponent("oddot/media-v1")
        try fm.createDirectory(at: packs, withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "../connectors/open-platform/media/ocr.json"),
                        to: packs.appendingPathComponent("ocr.json"))
        try config(root, #"{"version":1,"sources":{"wechat":false}}"#)
        _ = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(MediaQueueStore.queueCounts(root: root)["ocr"] == nil)
        try config(root, #"{"version":1,"sources":{"wechat":true}}"#)
        let original = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(original.rows.count == 1 && original.rows[0].text.contains("apricot"))
        precondition(MediaQueueStore.queueCounts(root: root)["ocr"]?.pending == 1)
        let canonical = """
            {"base":"\(absolute(snapshot))","kind":"wechat_snapshot","local":1,"local_type":3,"peer":"peer","server":42,"shard":"message_0.db","table":"\(table)","time":1700000001}
            """
        let hash = DreamInputs.hex(SHA256.hash(data: Data(canonical.utf8)))
        let expected = DreamInputs.hex(SHA256.hash(data: Data("wechat\0\(key)\0ocr\0\(hash)".utf8)).prefix(16))
        try sql(queue(root), "UPDATE jobs SET status='skipped' WHERE source='wechat'")
        _ = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(MediaQueueStore.queueCounts(root: root)["ocr"]?.pending == 1)
        try sql(queue(root), """
            CREATE TEMP TABLE verify(n INTEGER CHECK(n=1));
            INSERT INTO verify SELECT count(*) FROM jobs WHERE source='wechat' AND source_ref='\(key)'
              AND json_extract(locator_json,'$.kind')='wechat_snapshot' AND json_extract(locator_json,'$.server')=42
              AND instr(locator_json,'SECRET')=0 AND instr(locator_json,'apricot')=0
              AND locator_json='\(canonical)' AND job_id='\(expected)' AND scope_key='direct:id:peer';
            INSERT INTO staged_results SELECT source,source_ref,pack,media_kind,message_time_ms,chat_title,sender,mine,
                direct_key,scope_key,'h','hazelnut',1800000000000 FROM jobs WHERE source='wechat';
            UPDATE jobs SET status='done' WHERE source='wechat';
            """)
        let hidden = try WeChatSnapshot.searchLocal("hazelnut", root: root)
        precondition(hidden.isEmpty && search(root, "wechat", "hazelnut").isEmpty)
        _ = try MediaQueueStore.commitStagedBatch(root: root, now: now)
        let local = try WeChatSnapshot.searchLocal("hazelnut", root: root)
        let rows = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(local.count == 1 && rows.rows.count == 2 && local[0].body.contains("apricot"))
        precondition(rows.rows.contains { DreamStamp.signature($0) == DreamStamp.signature(original.rows[0]) })
        let mediaRef = DreamInputs.reference("wechat", "media:\(key):ocr")
        precondition(search(root, "wechat", "hazelnut").first?["ref"] as? String == mediaRef)
        let archive = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now, changedWeChatTables: [])
        precondition(archive.rows.map(\.ref) == [mediaRef])
        let messages = snapshot.appendingPathComponent("message/message_0.db")
        try sql(messages, "UPDATE \(table) SET local_id=8")
        _ = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(MediaQueueStore.queueCounts(root: root)["ocr"]?.pending == 1)
        try sql(queue(root), """
            CREATE TEMP TABLE verify(n INTEGER CHECK(n=1));
            INSERT INTO verify SELECT count(*) FROM jobs WHERE job_id!='\(expected)' AND json_extract(locator_json,'$.local')=8;
            INSERT INTO verify SELECT count(*) FROM jobs WHERE source='wechat';
            """)
        precondition(MediaQueueStore.cachedText(root: root, source: "wechat", sourceRef: key) == "hazelnut")
        try WeChatImportScope(mode: .deny, peers: ["id:peer"]).save(root)
        let excluded = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(excluded.rows.isEmpty && search(root, "wechat", "hazelnut").isEmpty)
        precondition(MediaQueueStore.cachedText(root: root, source: "wechat", sourceRef: key) == nil)
        try WeChatImportScope().save(root)
        try sql(messages, "DELETE FROM \(table)")
        let removed = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(removed.rows.isEmpty && search(root, "wechat", "hazelnut").isEmpty)
        try fm.copyItem(at: URL(fileURLWithPath: "../connectors/open-platform/media/transcribe.json"),
                        to: packs.appendingPathComponent("transcribe.json"))
        try sql(messages, """
            ALTER TABLE \(table) ADD COLUMN packed_info_data BLOB;
            INSERT INTO \(table) VALUES(9,0,1700000002,1,'<msg><voicemsg voicelength="2500"/></msg>',34,x'2a07120568656c6c6f');
            """)
        _ = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        try sql(queue(root), """
            CREATE TEMP TABLE verify(n INTEGER CHECK(n=1));
            INSERT INTO verify SELECT count(*) FROM jobs WHERE pack='transcribe'
                AND source_ref='\(table):message_0.db:l9' AND json_extract(locator_json,'$.local_type')=34
                AND (SELECT count(*) FROM json_each(locator_json))=9
                AND instr(locator_json,'packed')=0 AND instr(locator_json,'KgcSBWhlbGxv')=0;
            """)
        try MediaQueueStore.clearSource(root: root, source: "wechat")
        precondition(MediaQueueStore.cachedText(root: root, source: "wechat", sourceRef: key) == nil)
        print("PASS signed snapshot, pack gating, exact locator hash, skipped/replaced jobs, peer revocation and deleted messages")
    }
}
