import Combine
import CryptoKit
import Foundation
import SQLite3

/// Compile with Oddot/*.swift (excluding the desktop entry point) and
/// -D ODDOT_MEMORY_TEST. The optional signed fixture and Python layout are
/// identical to check-connectors.sh and exercise the live snapshot projection.
@main struct MediaQueueDreamChecks {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let then = Date(timeIntervalSince1970: 1_700_000_000.123)
    static func queue(_ root: URL) -> URL { root.appendingPathComponent("oddot/media-queue-v1.sqlite3") }

    static func sql(_ file: URL, _ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open(file.path, &handle) == SQLITE_OK else { throw MemoryTools.Issue.unavailable }
        sqlite3_busy_timeout(handle, 5000)
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            fatalError(String(cString: sqlite3_errmsg(handle)))
        }
    }

    @MainActor static func eventually(_ predicate: () -> Bool) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        preconditionFailure("Queue did not reach the expected state")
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
                INSERT INTO results SELECT source,source_ref,pack,media_kind,message_time_ms,chat_title,sender,mine,
                    direct_key,scope_key,'hash','orchard \(calls)',1800000000000,NULL,NULL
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
        let on = #"{"version":1,"sources":{"feishu":true,"account-feishu-2":false,"wechat":true}}"#
        try config(root, on)
        precondition(MediaQueueStore.isMultimodalEnabled(source: "feishu@2", root: root))
        precondition(MediaQueueStore.isMultimodalEnabled(source: "account-feishu-3", root: root))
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
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == nil)
        precondition(DreamImports([fixture], root: root).revisions == before.revisions)
        precondition(search(root, "feishu", "orchard").isEmpty)
        try snapshot.check()
        print("PASS single drain under repeated kicks, smooth counts and invisible staged results while Dreaming")

        activity.busy = false
        NotificationCenter.default.post(name: .init("oddot.multimodal.changed"), object: nil)
        try await eventually { updates.count == 3 }
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == "b1:c2")
        let empty = try MediaQueueStore.commitStagedBatch(root: root, now: now.addingTimeInterval(5))
        precondition(empty.count == 0 && empty.batchID == 1)
        let after = DreamImports([fixture], root: root)
        precondition(after.revisions["feishu"] == before.revisions["feishu"]! + "|mm:b1:c2")
        var ledger = DreamHistory()
        precondition(after.changes(since: ledger) == ["feishu"])
        after.record(in: &ledger, missing: [])
        precondition(DreamImports([fixture], root: root).changes(since: ledger).isEmpty)
        for row in base { ledger.seen[row.ref] = ledger.stamp(for: row) }
        let full = try read()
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
        try config(root, #"{"version":1,"sources":{"feishu":false}}"#)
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
        NotificationCenter.default.post(name: .init("oddot.mediaQueue.clearSource"), object: nil, userInfo: ["source": "feishu"])
        try await eventually { MediaQueueStore.queueCounts(root: root).isEmpty }
        precondition(MediaQueueStore.committedWatermark(root: root, source: "feishu") == nil)
        runtime.stop()
        print("PASS 90-second quiet window, 50-item/30-second cap, active lease and source clear notification")

        try sql(queue(root), """
            INSERT INTO results(source,source_ref,pack,media_kind,message_time_ms,scope_key,content_hash,extracted_text,created_at)
            VALUES ('wechat','x','ocr','image',1700000000123,'p','h','direct',1800000000000),
                   ('wechat','y','ocr','image',1700000000124,'room@chatroom','h','group',1800000000000),
                   ('wechat-export','z','ocr','image',1700000000125,'id:room@chatroom','h','export',1800000000000);
            """)
        let committed = try MediaQueueStore.commitStagedBatch(root: root, now: now)
        precondition(committed.batchID == 2 && committed.count == 3)
        let allow = WeChatImportScope(mode: .allow, peers: ["p"])
        let direct = try MediaQueueStore.committedResults(root: root, source: "wechat", start: then, end: now, wechatScope: allow)
        let blocked = try MediaQueueStore.committedResults(root: root, source: "wechat-export", start: then, end: now,
                                                         wechatScope: .init(group: false))
        precondition(direct.map(\.extractedText) == ["direct"] && blocked.isEmpty)
        let boundary = try MediaQueueStore.committedResults(root: root, source: "wechat", start: then,
                                                           end: Date(timeIntervalSince1970: 1_700_000_000.124))
        precondition(boundary.map(\.sourceRef) == ["x"])
        try MediaQueueStore.clearSource(root: root, source: "wechat")
        precondition(MediaQueueStore.cachedText(root: root, source: "wechat", sourceRef: "x") == nil)
        precondition(MediaQueueStore.committedWatermark(root: root, source: "wechat-export") == "b2:c1")
        print("PASS half-open millisecond windows, selected WeChat peers, export types and isolated purging")

        let fixtureURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Oddot-WeChat.zip")
        if fm.fileExists(atPath: fixtureURL.path) { try snapshotChecks(root: root, package: fixtureURL) }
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
        try Data("blueberry receipt".utf8).write(to: media.appendingPathComponent("42.txt"))
        let locator = WeChatMediaJob.Locator(base: base.path, shard: "message_0.db", table: table,
                                            peer: "peer", server: 42, local: 1, time: 1_700_000_001)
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
        precondition(MediaQueueStore.committedWatermark(root: root, source: "wechat") == "b1:c1")
        precondition(MediaQueueStore.queueCounts(root: root)["document"]?.done == 1)
        precondition(MediaQueueStore.cachedText(root: root, source: "wechat", sourceRef: job.sourceRef) == "blueberry receipt")
        print("PASS bundled Python drain, deduplicated locator, real document extraction and idle publication")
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
        let original = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(original.rows.count == 1 && original.rows[0].text.contains("apricot"))
        precondition(MediaQueueStore.queueCounts(root: root)["ocr"]?.pending == 1)
        try sql(queue(root), """
            CREATE TEMP TABLE verify(n INTEGER CHECK(n=1));
            INSERT INTO verify SELECT count(*) FROM jobs WHERE source='wechat' AND source_ref='\(key)'
              AND json_extract(locator_json,'$.kind')='wechat_snapshot' AND json_extract(locator_json,'$.server')=42
              AND instr(locator_json,'SECRET')=0 AND instr(locator_json,'apricot')=0;
            INSERT INTO results SELECT source,source_ref,pack,media_kind,message_time_ms,chat_title,sender,mine,
                direct_key,scope_key,'h','hazelnut',1800000000000,NULL,NULL FROM jobs WHERE source='wechat';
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
        try WeChatImportScope(mode: .deny, peers: ["peer"]).save(root)
        let excluded = try DreamInputs.read(root: root, sources: ["wechat"], start: then, end: now)
        precondition(excluded.rows.isEmpty && search(root, "wechat", "hazelnut").isEmpty)
        print("PASS signed snapshot metadata, locator-only jobs, persistent cache, historical table bypass and scope revocation")
    }
}
