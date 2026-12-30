import CryptoKit
import Foundation
import SQLite3

/// A standalone fixture for the already-exported SQLite format. No external
/// reader, account, platform installation or real profile is involved.
@MainActor enum WeChatSnapshotChecks {
    static func checkExport(root: URL) async throws {
        let source = ExtraSource.info("wechat-export")!
        let file = root.appendingPathComponent("sample.csv")
        let csv = """
            chat,chat_id,timestamp,text
            Studio,wxid_a,1750000000,one
            Studio,team@chatroom,1750000001,two
            """
        try Data(csv.utf8).write(to: file)
        let options = try ExtraSource.wechatConversations(path: file.path)
        precondition(options.map(\.id) == ["id:wxid_a", "id:team@chatroom"] && source.receipt(root) == nil)
        let refresh = SourceRefresh()
        let initial = try JSONDecoder().decode(ExtraSource.Receipt.self,
            from: Data(#"{"scope":"old.csv","count":7,"date":1}"#.utf8))
        precondition(initial.wechatScope == nil)
        let allow = WeChatImportScope(mode: .allow, peers: ["id:team@chatroom"])
        let first = await refresh.refresh(source, root: root, selection: file.path, wechatScope: allow)
        precondition(first && source.receipt(root)?.count == 1 && source.receipt(root)?.wechatScope == allow)
        let old = try DreamInputs.read(root: root, sources: [source.id], start: Date(timeIntervalSince1970: 1750000000),
                                       end: Date(timeIntervalSince1970: 1750000002))
        let legacyBody = #"["1750000001", null, "two"]"#
        let oldKey = SHA256.hash(data: Data(legacyBody.utf8)).map { String(format: "%02x", $0) }.joined()
        let oldRef = DreamInputs.reference(source.id, "[\"id:team@chatroom\", \"Studio\", \"\(oldKey)\"]")
        precondition(old.rows.first?.ref == oldRef)
        try Data((csv + "\nNew,wxid_b,1750000002,three\nRenamed,team@chatroom,1750000003,four").utf8).write(to: file)
        let timed = await refresh.refresh(source, root: root)
        precondition(timed && source.receipt(root)?.count == 2 && source.receipt(root)?.wechatScope == allow)
        let app = OddotStore(dataFolder: root.appendingPathComponent("desktop"))
        let memory = MemoryStore(folder: root.appendingPathComponent("memory"))
        var clock = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 10))!
        var ledger = DreamHistory()
        ledger.initialStart = clock.addingTimeInterval(-3600)
        ledger.cursor = clock
        ledger.deltaModeEnabled = true
        try ledger.save(app.home)
        var calls = 0
        let engine = DreamingEngine(clock: { clock }, sources: { [source.id] }, sourceRoot: root, answer: { _ in
            calls += 1
            return #"{"summary":"ok","edits":[]}"#
        })
        let runtime = DreamRuntime(engine: engine)
        let imported = DreamImports([source.item(root)])
        guard let due = ledger.nextTrigger else { preconditionFailure("missing export window") }
        clock = due
        try await runtime.advance(to: clock, app: app, library: memory, imports: imported)
        precondition(calls == 1 && runtime.history.seen.values.filter { $0.source == source.id }.count == 2)
        precondition(runtime.history.pendingCount == 0 && imported.changes(since: runtime.history).isEmpty)
        try await runtime.advance(to: clock, app: app, library: memory, manual: true, imports: imported)
        precondition(calls == 1 && runtime.history.cursor == clock)
        let empty = WeChatImportScope(mode: .allow)
        let cleared = await refresh.refresh(source, root: root, selection: file.path, wechatScope: empty)
        precondition(cleared && source.receipt(root)?.count == 0)
        try Data("bad".utf8).write(to: file)
        let failed = await refresh.refresh(source, root: root, selection: file.path, wechatScope: .init())
        precondition(!failed && source.receipt(root)?.wechatScope == empty)
        precondition(DreamImports([source.item(root)]).revisions.isEmpty)
        try Data(csv.utf8).write(to: file)
        let resumed = await refresh.refresh(source, root: root)
        precondition(resumed && source.receipt(root)?.count == 0)
        let richFile = root.appendingPathComponent("rich.jsonl")
        let lines = """
            {"_type":"header","chatlab":{"version":"0.0.2"},"meta":{"platform":"wechat","ownerId":"owner","groupId":"team@chatroom","name":"Studio"}}
            {"_type":"message","sender":"owner","accountName":"Me","type":1,"timestamp":1750000001,"content":null,"ocrText":"orchard wxid_hidden","platformMessageId":"photo"}
            {"_type":"message","sender":"p2","accountName":"B","type":2,"timestamp":1750000002,"content":null,"voiceText":"lakeside"}
            {"_type":"message","sender":"p2","accountName":"B","type":3,"timestamp":1750000003,"content":null,"caption":"sailing"}
            {"_type":"message","sender":"p2","accountName":"B","type":25,"timestamp":1750000004,"content":"weekend","replyToMessageId":"photo"}
            """
        try Data(lines.utf8).write(to: richFile)
        let archiveHits = try WeChatQuery.searchArchive(richFile, keyword: "orchard")
        precondition(archiveHits.count == 2 && archiveHits.first?.mine == true)
        precondition(!archiveHits.contains { $0.body.contains("wxid_") })
        let synced = await refresh.refresh(source, root: root, selection: richFile.path, wechatScope: allow)
        precondition(synced && source.receipt(root)?.count == 4)
        let exported = try DreamInputs.read(root: root, sources: [source.id], start: Date(timeIntervalSince1970: 1750000000),
                                            end: Date(timeIntervalSince1970: 1750000010))
        precondition(exported.rows.count == 4 && exported.rows[0].mine == true && exported.rows[1].mine == false)
        let tools = MemoryTools(root: root, includePrivate: true, sources: [source.id])
        for term in ["orchard", "lakeside", "sailing", "weekend"] {
            let search = tools.invoke(["name": "database_search", "arguments": ["source": source.id, "query": term]])
            let matches = search["items"] as? [MemoryTools.Object] ?? []
            let expected = exported.rows.filter { $0.text.contains(term) }.map(\.ref)
            precondition(!matches.isEmpty && Set(matches.compactMap { $0["ref"] as? String }) == Set(expected))
        }
        let removed = await refresh.refresh(source, root: root, selection: richFile.path, wechatScope: empty)
        precondition(removed && source.receipt(root)?.count == 0)
        let denied = tools.invoke(["name": "database_search", "arguments": ["source": source.id, "query": "orchard"]])
        precondition((denied["items"] as? [MemoryTools.Object])?.isEmpty == true)
        print("PASS offline archive, scoped export evidence, matching search references and cache revocation")
        print("PASS WeChat export list, manual and scheduled scope, rename, empty cache and failed change")
    }

    static func run(root: URL, hub: ConnectorHub) async throws {
        precondition(WeChatPackage.approved(GuidePackFA0CAAE7Index.sha256))
        let fm = FileManager.default
        let folder = root.appendingPathComponent("wechat/snapshot")
        func seed(_ path: String, _ sql: String) throws {
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var db: OpaquePointer?
            guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
            defer { sqlite3_close(db) }
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        func table(_ name: String) -> String {
            "Msg_" + Insecure.MD5.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let ts = Int(Date().timeIntervalSince1970) - 1000
        let d = Date(timeIntervalSince1970: Double(ts))
        try seed(
            "contact/contact.db",
            """
            CREATE TABLE contact(username,remark,nick_name,delete_flag,verify_flag);
            INSERT INTO contact VALUES ('p1','Ada','same',0,0),('p2','Bea','same',0,0),
                ('room@chatroom','Studio','',0,0),('gh_news','Official','',0,1);
            """)
        let create = ["p1", "p2", "room@chatroom", "gh_news"].map {
            "CREATE TABLE \(table($0))(local_id,server_id,create_time,real_sender_id,message_content,local_type);"
        }.joined()
        try seed(
            "message/message_0.db",
            """
            CREATE TABLE Name2Id(user_name,is_session);
            INSERT INTO Name2Id VALUES ('p1',1),('p2',1),('room@chatroom',1),('gh_news',1),('owner',0);
            \(create)
            INSERT INTO \(table("p1")) VALUES (1,111,\(ts),1,'exhibition',1),(2,112,\(ts+1),5,'confirmed',1),
                (3,113,\(ts+2),1,'FORBIDDEN_STICKER',47),(4,114,\(ts+10),1,'outside window',1);
            INSERT INTO \(table("p2")) VALUES (5,115,\(ts+3),5,'second chat',1),(6,116,\(ts+4),2,'验证码 000000',1);
            INSERT INTO \(table("room@chatroom")) VALUES (7,117,\(ts+5),1,'p1:'||char(10)||'group note',1);
            INSERT INTO \(table("gh_news")) VALUES (8,118,\(ts+6),4,'FORBIDDEN',1);
            """)
        func window() throws -> [DreamEvidence] {
            let data = try DreamInputs.read(root: root, sources: ["wechat"], start: d, end: d.addingTimeInterval(10))
            return data.rows.filter { $0.source == "wechat" }
        }
        let selection = ReviewActivitySelection("wechat")
        precondition(selection.readable(in: hub.items).isEmpty)
        precondition(DaySignal.load(date: d, enabled: ["wechat"], root: root).isEmpty)
        let off = try window()
        let hits = try WeChatSnapshot.searchLocal("exhibition", root: root)
        precondition(off.isEmpty && hits.count == 1 && !WeChatSnapshot.permitted(root))
        try hub.setWeChatDreaming(true)
        try await wait(hub)
        var imported = hub.items.first { $0.id == "wechat" }!
        imported.selected = true
        imported.connected = true
        precondition(selection.readable(in: [imported]) == ["wechat"])
        imported.paused = true
        precondition(selection.readable(in: [imported]).isEmpty)
        var cal = Calendar(identifier: .gregorian)
        let offset = 12 * 3600 - (ts % 86400)
        cal.timeZone = TimeZone(secondsFromGMT: offset)!
        let chart = DaySignal.load(date: d, enabled: ["wechat"], root: root, calendar: cal)
        precondition(chart.count == 1 && chart[0].count == 6 && chart[0].hours[12] == 6)
        precondition(!chart[0].summary(false).contains("confirmed"))
        precondition(tryHours(root, cal, d.addingTimeInterval(1), d.addingTimeInterval(3)) == 1)
        let rows = try window()
        precondition(rows[0].directKey == rows[1].directKey && rows[0].directKey != nil)
        precondition(rows[0].directKey != rows[2].directKey && rows[4].directKey == nil)
        precondition(rows.count == 5 && rows.first?.mine == false && rows[1].mine == true)
        precondition(rows[3].text == "[redacted]" && rows[4].text == "group note")
        precondition(rows.allSatisfy { !$0.text.contains("FORBIDDEN") })
        let again = try window()
        precondition(rows.map(\.ref) == again.map(\.ref))
        let recent = try WeChatSnapshot.recent(
            root: root, names: ["one": "Ada", "two": "same", "three": "Studio"], at: Date())
        precondition(recent == ["one": 4])
        let normalized = try WeChatSnapshot.recent(root: root, names: ["solo": " A.da 🌟 "], at: Date())
        precondition(normalized == ["solo": 4])
        let ambiguous = try WeChatSnapshot.recent(root: root, names: ["one": "Ada", "two": "A DA"], at: Date())
        precondition(ambiguous.isEmpty)
        let partial = try WeChatSnapshot.recent(root: root, names: ["one": "Ad"], at: Date())
        precondition(partial.isEmpty)
        let request: MemoryTools.Object = [
            "name": "database_search", "arguments": ["source": "wechat", "query": "exhibition"],
        ]
        let reader = MemoryTools(root: root, includePrivate: true, sources: ["wechat"])
        let scoped = reader.invoke([
            "name": "database_search", "arguments": ["source": "wechat", "chat": "Ada", "chat_type": "direct"],
        ])
        let scopedRows = scoped["items"] as? [MemoryTools.Object] ?? []
        precondition(
            scopedRows.count == 3 && scopedRows.allSatisfy { ($0["title"] as? String)?.hasPrefix("单聊") == true })
        let result = reader.invoke(request)
        precondition((result["items"] as? [MemoryTools.Object])?.first?["ref"] as? String == rows[0].ref)
        precondition(
            MemoryTools(root: root, includePrivate: false, sources: ["wechat"]).invoke(request)["error"] != nil)
        let chats = try WeChatSnapshot.conversations(root: root)
        precondition(Set(chats.map(\.id)) == ["p1", "p2", "room@chatroom"])
        precondition(chats.filter { $0.kind == .group }.map(\.name) == ["Studio"])
        let allow = WeChatImportScope(mode: .allow, peers: ["p2", "room@chatroom"])
        try hub.setWeChatScope(allow)
        try await wait(hub)
        let saved = try WeChatImportScope.load(root)
        precondition(saved == allow && hub.items.first { $0.id == "wechat" }?.wechatScope == allow)
        let included = try window()
        let blockedHits = try WeChatSnapshot.searchLocal("exhibition", root: root)
        let counts = try WeChatSnapshot.recent(root: root, names: ["1": "Ada", "2": "Bea"], at: Date())
        let latest = try WeChatSnapshot.latestText(root)
        precondition(included.map(\.ref) == rows.dropFirst(2).map(\.ref))
        precondition(blockedHits.isEmpty && counts == ["2": 2] && latest == d.addingTimeInterval(5))
        precondition((reader.invoke(request)["items"] as? [MemoryTools.Object])?.isEmpty == true)
        precondition(tryHours(root, cal, d, d.addingTimeInterval(20)) == 3)
        try WeChatImportScope(mode: .deny, group: false, peers: ["p2"]).save(root)
        let blocked = try window()
        precondition(blocked.map(\.ref) == rows.prefix(2).map(\.ref))
        try WeChatImportScope(direct: false).save(root)
        let group = try window()
        precondition(group.count == 1 && group.first?.text == "group note")
        try WeChatImportScope(mode: .allow).save(root)
        let empty = try window()
        let selectable = try WeChatSnapshot.conversations(root: root)
        precondition(empty.isEmpty && selectable.count == 3)
        try Data("{}".utf8).write(to: WeChatImportScope.file(root))
        precondition(!WeChatSnapshot.permitted(root))
        precondition((try? WeChatSnapshot.searchLocal("exhibition", root: root)) == nil)
        try hub.setWeChatScope(.init())
        try await wait(hub)
        let restored = try window()
        precondition(restored.count == rows.count)
        print("PASS WeChat conversation list, allow/block rules, types, empty scope, invalid rules and filtered reads")

        // The newest text and last_ok are unchanged. Only an import inside
        // the selected conversation should change the local revision.
        try hub.setWeChatScope(WeChatImportScope(mode: .allow, peers: ["p1"]))
        try await wait(hub)
        let before = DreamImports(hub.items)
        let historical = ts - 365 * 86400
        try seed("message/message_0.db", "INSERT INTO \(table("p2")) VALUES (10,210,\(historical),2,'excluded',1)")
        await hub.refreshAndWait()
        precondition(DreamImports(hub.items).revisions == before.revisions)
        try seed("message/message_0.db", "INSERT INTO \(table("p1")) VALUES (11,211,\(historical),1,'archive',1)")
        await hub.refreshAndWait()
        let after = DreamImports(hub.items)
        precondition(after.revisions != before.revisions && after.wechatTables?.count == 1)
        try await checkDreamImports(root: root, hub: hub, date: d, historical: historical, add: { id in
            try seed("message/message_0.db",
                "INSERT INTO \(table("p1")) VALUES (\(id),\(id+200),\(historical-id),1,'new archive',1)")
        })
        try hub.setWeChatScope(.init())
        try await wait(hub)
        // Seed after the scheduler assertions so its exact pending counts remain independent.
        let rich = ts + 100
        try seed("message/message_0.db", """
            ALTER TABLE \(table("p1")) ADD COLUMN packed_info_data BLOB;
            ALTER TABLE \(table("p1")) ADD COLUMN compress_content BLOB;
            INSERT INTO \(table("p1")) VALUES
            (100,300,\(rich),1,'<msg><voicemsg voicelength="2500"/></msg>',34,x'2a07120568656c6c6f',NULL),
            (101,301,\(rich+1),1,'<msg><img width="720" height="540" ocr="sketch" aeskey="NEVER"/></msg>',3,NULL,NULL),
            (102,302,\(rich+2),5,'<msg><videomsg playlength="7" caption="sunrise"/></msg>',43,NULL,NULL),
            (103,303,\(rich+3),1,'',\(57 << 32 | 49),NULL,
                '<msg><appmsg><type>57</type><title>yes</title><refermsg><content>lunch wxid_secret</content></refermsg></appmsg></msg>'),
            (104,304,\(rich+4),1,'<msg><appmsg><type>19</type><recorditem><![CDATA[<recordinfo><datalist><dataitem><datadesc>hike</datadesc></dataitem></datalist></recordinfo>]]></recorditem></appmsg></msg>',49,NULL,NULL),
            (105,305,\(rich+5),1,'<msg><appmsg><type>6</type><title>report.pdf</title></appmsg></msg>',49,NULL,NULL),
            (106,306,\(rich+6),1,'<msg><appmsg><type>5</type><title>launch</title><url>https://invalid/?token=NEVER</url></appmsg></msg>',49,NULL,NULL),
            (107,307,\(rich+7),1,'<msg><img ocr="token=NEVER"/></msg>',3,NULL,NULL),
            (108,308,\(rich+8),1,'<msg><img ocr="NEVER"/>',3,NULL,NULL),
            (109,309,\(rich+9),1,'NEVER',10000,NULL,NULL);
            INSERT INTO \(table("room@chatroom")) VALUES (100,300,\(rich),1,
                'p1:'||char(10)||'<msg><voicemsg transcript="onlygroup"/></msg>',34);
            """)
        let start = Date(timeIntervalSince1970: Double(rich))
        let end = start.addingTimeInterval(20)
        try WeChatImportScope(mode: .allow, group: false, peers: ["p1"]).save(root)
        let batch = try DreamInputs.read(root: root, sources: ["wechat"], start: start, end: end)
        let bodies = batch.rows.map(\.text).joined()
        precondition(batch.unavailable.isEmpty && batch.rows.count == 9)
        precondition(!bodies.contains("NEVER") && !bodies.contains("wxid_") && !bodies.contains("onlygroup"))
        precondition(batch.rows[2].mine == nil && batch.rows[0].mine == false)
        let metadata = try DreamInputs.read(root: root, sources: ["wechat"], start: start, end: end, referencesOnly: true)
        precondition(Set(metadata.rows.map(\.ref)) == Set(batch.rows.map(\.ref)))
        for term in ["hello", "sketch", "sunrise", "lunch", "hike", "report.pdf", "launch"] {
            let local = try WeChatSnapshot.searchLocal(term, root: root)
            let search = reader.invoke(["name": "database_search", "arguments": ["source": "wechat", "query": term]])
            let result = search["items"] as? [MemoryTools.Object]
            precondition(local.count == 1 && result?.count == 1, "missing rich hit \(term)")
            precondition(result?.first?["ref"] as? String == batch.rows.first { $0.text.contains(term) }?.ref)
        }
        let last = try WeChatSnapshot.latestText(root)
        precondition(last == start.addingTimeInterval(8) && tryHours(root, cal, start, end) == 9)
        try WeChatImportScope(direct: false).save(root)
        let room = try DreamInputs.read(root: root, sources: ["wechat"], start: start, end: end)
        precondition(room.rows.count == 1 && room.rows.first?.text.contains("onlygroup") == true)
        let excluded = try WeChatSnapshot.searchLocal("sketch", root: root)
        precondition(excluded.isEmpty)
        try WeChatImportScope().save(root)
        print("PASS scoped media, AppMsg, metadata-only scans, opaque refs and redaction across WeChat search and Dreaming")
        try hub.setWeChatDreaming(false)
        try await wait(hub)
        precondition(reader.invoke(request)["error"] != nil && DreamImports(hub.items).revisions["wechat"] == nil)
        try hub.setWeChatDreaming(true)
        try await wait(hub)
        hub.setSelected("wechat", false)
        precondition(DaySignal.load(date: d, enabled: ["wechat"], root: root).isEmpty)
        precondition(!WeChatSnapshot.permitted(root) && reader.invoke(request)["error"] != nil)
        hub.setSelected("wechat", true)
        print(
            "PASS WeChat package, independent AI scope, direction, time bounds, deduplication, privacy, frequency and revocation"
        )
    }
    static func checkDreamImports(root: URL, hub: ConnectorHub, date: Date, historical: Int,
                                  add: @escaping (Int) throws -> Void) async throws {
        let base = root.appendingPathComponent("check-imports")
        let app = OddotStore(dataFolder: base.appendingPathComponent("desktop"))
        let library = MemoryStore(folder: base.appendingPathComponent("memory"))
        app.account = WorkAccount(signedIn: true)
        let now = Calendar.current.startOfDay(for: date).addingTimeInterval(36 * 3600)
        var clock = now
        let later = OddotStore(dataFolder: base.appendingPathComponent("later/desktop"))
        later.account = WorkAccount(signedIn: true)
        let deferred = DreamingEngine(clock: { clock }, sources: { ["wechat"] }, answer: { _ in
            preconditionFailure("Deferred setup must never call the model")
        })
        later.prepareFirstDream(engine: deferred)
        precondition(later.chooseFirstDream(nil, engine: deferred))
        let waiting = DreamRuntime(engine: deferred, hub: hub)
        waiting.tick(app: later, memories: library)
        precondition(!waiting.busy && !later.memoryReadOnly)
        waiting.runNow(app: later, memories: library)
        precondition(later.firstPanel == .sources && !waiting.busy)
        let todo = JournalTodo(text: "before")
        precondition(app.persist(todo))
        precondition(library.add(title: "before", body: "local"))
        let record = library.records[0]
        var selected = Set<String>()
        var imported = 0
        var cancel = false
        var editDuringImport = false
        var runtime: DreamRuntime!
        let book = BriefingStore { _ in "Synthetic review" }
        let engine = DreamingEngine(book: book, clock: { clock }, sources: { selected }, initialDays: 7,
            answer: { prompt in
                if runtime == nil {
                    precondition(app.memoryReadOnly && library.dreamWriting && app.dreamSafeAccess == .memory)
                    precondition(!library.save(record) && !library.remove(record.id) && !library.error)
                    precondition(!app.persist(JournalTodo(text: "blocked")))
                    app.discardTodo(todo)
                    precondition(app.desk.todos.contains { $0.id == todo.id })
                } else {
                    precondition(!app.memoryReadOnly && !library.dreamWriting && app.dreamSafeAccess == .full)
                    // Historical rows join the scheduled window. A retry with no
                    // remaining forward window can still run the dedicated late pass.
                    let expected = imported == 0 ? 4 : imported == 1 ? 2 : 1
                    precondition(prompt.contains("is_late=\(expected)") &&
                        (prompt.contains("· increment ·") || (imported >= 4 && prompt.contains("· late ·"))),
                        "historical evidence must retain its original classification")
                }
                app.navigate(.page(.memory))
                precondition(app.section == .memory && library.matching("before").count == 1)
                app.navigate(.page(.work))
                precondition(app.section == .work)
                if runtime != nil {
                    imported += 1
                    if imported == 1 {
                        // Two arrivals while the model works wait for the next clock window.
                        for id in [12, 13] {
                            try add(id)
                            await hub.refreshAndWait()
                            runtime.tick(app: app, memories: library)
                        }
                    }
                    if cancel { runtime.setPaused(true, app: app) }
                    if editDuringImport {
                        editDuringImport = false
                        var edited = todo
                        edited.priority = true
                        precondition(app.persist(edited))
                    }
                }
                return #"{"summary":"ok","edits":[]}"#
            })
        func settle() async throws {
            for _ in 0..<500 where runtime.busy { try await Task.sleep(for: .milliseconds(20)) }
            precondition(!runtime.busy && !app.memoryReadOnly && !library.dreamWriting,
                         "stage \(runtime.running ?? "-") calls \(imported) issue \(runtime.issue ?? "-")")
        }
        func refreshBeforeDeadline(calls: Int, pending: Int, deadline: Date) async throws {
            precondition(clock < deadline)
            let cursor = runtime.history.cursor
            let anchor = runtime.history.manualAnchor
            for _ in 0..<3 {
                await hub.refreshAndWait()
                runtime.tick(app: app, memories: library)
                precondition(!runtime.busy && runtime.importOffer == nil && imported == calls)
            }
            // The local inspection runs independently of the model. Wait for
            // its persisted receipt so a missing inspection cannot pass as quiet.
            guard let revision = DreamImports(hub.items).revisions["wechat"] else {
                preconditionFailure("missing selected snapshot revision")
            }
            for _ in 0..<500 {
                if let state = try DreamImportMonitor.read(app.home).sources["wechat"], state.revision == revision {
                    precondition(state.pending.count == pending)
                    break
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            let inspected = try DreamImportMonitor.read(app.home).sources["wechat"]
            precondition(inspected?.revision == revision && inspected?.pending.count == pending)
            precondition(!runtime.busy && runtime.importOffer == nil && imported == calls
                && runtime.history.cursor == cursor && runtime.history.manualAnchor == anchor
                && runtime.nextTrigger == deadline && DreamImports(hub.items).changes(since: runtime.history).contains("wechat"))
        }
        // Finish a first run without WeChat, then authorize its existing snapshot.
        _ = try engine.command("dream_first", args: [:], app: app, memories: library)
        await engine.job?.value
        precondition(engine.failure == nil && !app.memoryReadOnly)
        var history = try DreamHistory.read(app.home)
        precondition(history.cursor == clock)
        history.deltaModeEnabled = true
        history.initialStart = clock.addingTimeInterval(-3600)
        try history.save(app.home)
        engine.sourceRoot = root
        selected = ["wechat"]
        runtime = DreamRuntime(engine: engine, hub: hub)
        runtime.load(app)
        guard let firstDue = runtime.nextTrigger else { preconditionFailure("missing first interval") }
        clock = firstDue.addingTimeInterval(-1)
        try await refreshBeforeDeadline(calls: 0, pending: 4, deadline: firstDue)
        clock = firstDue
        runtime.tick(app: app, memories: library)
        try await settle()
        let firstWindow = runtime.history.seen.values.filter { $0.source == "wechat" }
        precondition(firstWindow.count == 4 && imported == 1 && runtime.issue == nil)
        precondition(firstWindow.filter { $0.at.timeIntervalSince1970 <= Double(historical) }.count == 1)
        precondition(runtime.history.manualAnchor == nil && runtime.history.cursor == firstDue)
        // Records 12 and 13 arrived after this input snapshot. Neither the
        // completion callback nor later connector refreshes may submit them.
        guard let secondDue = runtime.nextTrigger, secondDue > firstDue else {
            preconditionFailure("missing second interval")
        }
        clock = secondDue.addingTimeInterval(-1)
        try await refreshBeforeDeadline(calls: 1, pending: 2, deadline: secondDue)
        clock = secondDue
        runtime.tick(app: app, memories: library)
        try await settle()
        let organized = runtime.history.seen.values.filter { $0.source == "wechat" }
        precondition(organized.count == 6 && imported == 2 && runtime.issue == nil,
                     "records \(organized.count) calls \(imported) issue \(runtime.issue ?? "-")")
        precondition(organized.filter { $0.at.timeIntervalSince1970 <= Double(historical) }.count == 3)
        precondition(runtime.history.manualAnchor == nil && runtime.history.cursor == clock)
        precondition(runtime.history.initialStart == history.initialStart && app.section == .work)
        precondition(DreamImports(hub.items).changes(since: runtime.history).isEmpty)
        // A fresh runtime recovers receipts without spending another model call.
        runtime = DreamRuntime(engine: engine, hub: hub)
        runtime.tick(app: app, memories: library)
        try await settle()
        precondition(imported == 2 && runtime.history.cursor == secondDue)
        // A one-off scan must leave the next automatic deadline alone.
        let nextBeforeManual = runtime.nextTrigger
        clock.addTimeInterval(17 * 60)
        runtime.runNow(app: app, memories: library)
        try await settle()
        precondition(imported == 2 && runtime.history.manualAnchor == nil)
        let anchor = runtime.history.manualAnchor
        guard let anchoredDue = runtime.nextTrigger, anchoredDue == nextBeforeManual && anchoredDue == secondDue.addingTimeInterval(runtime.history.period) else {
            preconditionFailure("manual scan moved the next deadline")
        }
        clock.addTimeInterval(1)
        try add(14)
        await hub.refreshAndWait()
        app.homeAccess = .memory
        runtime.tick(app: app, memories: library)
        precondition(!runtime.busy)
        app.homeAccess = .full
        clock = anchoredDue.addingTimeInterval(-1)
        try await refreshBeforeDeadline(calls: 2, pending: 1, deadline: anchoredDue)
        cancel = true
        clock = anchoredDue
        runtime.tick(app: app, memories: library)
        try await settle()
        precondition(runtime.history.manualAnchor == anchor)
        precondition(runtime.paused && imported == 3 && !DreamImports(hub.items).changes(since: runtime.history).isEmpty)
        runtime.tick(app: app, memories: library)
        precondition(!runtime.busy)
        cancel = false
        clock.addTimeInterval(5)
        runtime.runNow(app: app, memories: library)
        try await settle()
        precondition(imported == 4 && !runtime.paused && runtime.history.seen.values.filter { $0.source == "wechat" }.count == 7)
        let retainedDeadline = anchoredDue.addingTimeInterval(runtime.history.period)
        precondition(runtime.history.manualAnchor == anchor && runtime.nextTrigger == retainedDeadline)
        precondition(library.save(record) && app.persist(todo) && app.dreamSafeAccess == .full)
        // No new hub revision. Only a manual scan sees this old row. A local
        // edit during that scan must preserve the same scope for the next tick.
        try add(15)
        clock.addTimeInterval(1)
        editDuringImport = true
        runtime.runNow(app: app, memories: library)
        try await settle()
        precondition(!editDuringImport && imported == 5 && runtime.issue == nil && runtime.history.retry == nil)
        precondition(runtime.history.seen.values.filter { $0.source == "wechat" }.count == 7)
        precondition(DreamImports(hub.items).changes(since: runtime.history).isEmpty)
        clock.addTimeInterval(65)
        runtime.tick(app: app, memories: library)
        try await settle()
        precondition(imported == 6 && runtime.history.manualAnchor == anchor && runtime.issue == nil)
        precondition(runtime.nextTrigger == retainedDeadline)
        precondition(runtime.history.seen.values.filter { $0.source == "wechat" }.count == 8)
        precondition(app.desk.todos.first { $0.id == todo.id }?.priority == true)
        print("PASS automatic tick resumes interrupted manual backfill without changing schedule or charging retries")
        print("PASS scoped WeChat refreshes stay local; scheduled windows, queued arrivals, pause, manual backfill and restart verified")
    }

    static func tryHours(_ root: URL, _ calendar: Calendar, _ from: Date, _ until: Date) -> Int? {
        try? WeChatSnapshot.messageHours(root: root, day: DateInterval(start: from, end: until), calendar: calendar).reduce(0,+)
    }
    static func wait(_ hub: ConnectorHub) async throws {
        for _ in 0..<200 where hub.refreshing { try await Task.sleep(for: .milliseconds(20)) }
        precondition(!hub.refreshing)
    }
}
