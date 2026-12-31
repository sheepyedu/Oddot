import Foundation
import SQLite3

extension MemoryTools {
    private static let feishuKinds = "('text','post','interactive','merge_forward','audio','image','media','video','file','folder')"
    private static let visibleFeishu = """
        FROM messages m JOIN chats c ON m.chat=c.id JOIN account a ON m.mine=(m.sender=a.uid)
        WHERE c.active=1 AND COALESCE(c.error,'')='' AND m.deleted=0 AND m.sender NOT IN ('','unknown')
        """

    /// Recheck attachment parents against the installed snapshot, never the
    /// queue's own copy of title, peer or timestamp. The caller batches IDs.
    static func visibleMediaParents(_ media: [MediaCommittedResult], source: String, root: URL) throws -> [MediaCommittedResult] {
        let im = ConnectorAccount.provider(source) == "feishu"
        guard im || source == "feishu-workspace" || source == "wechat-export",
              let file = projection(source)?.file else { return [] }
        func strippingIndex(_ key: String, _ separator: String) -> String {
            guard let marker = key.range(of: separator, options: .backwards),
                  Int(key[marker.upperBound...]) != nil else { return key }
            return String(key[..<marker.lowerBound])
        }
        let parents: [[String]] = media.map { item in
            let id = strippingIndex(item.sourceRef, im ? ":img:" : ":attachment:")
            return source == "feishu-workspace" ? [id, strippingIndex(id, ":part:")] : [id]
        }
        return try withCache(root: root, file: file) { db in
            let sql = im ? """
                SELECT m.id,c.id,m.ts \(visibleFeishu)
                  AND m.kind IN ('image','audio','media','video','file','post')
                  AND m.id IN (SELECT value FROM json_each(?))
                """ : "SELECT id,'',ts FROM events WHERE id IN (SELECT value FROM json_each(?))"
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let keys = String(decoding: try JSONEncoder().encode(parents.flatMap { $0 }), as: UTF8.self)
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement,
                  sqlite3_bind_text(statement, 1, keys, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
            else { throw Issue.unavailable }
            var visible = [String: (chat: String, time: Int64)]()
            while true {
                try Task.checkCancellation()
                switch sqlite3_step(statement) {
                case SQLITE_ROW:
                    if let id = sqlite3_column_text(statement, 0), let chat = sqlite3_column_text(statement, 1) {
                        visible[String(cString: id)] = (String(cString: chat), sqlite3_column_int64(statement, 2))
                    }
                case SQLITE_DONE:
                    return zip(media, parents).compactMap { item, ids in
                        let time = Int64((item.messageDate.timeIntervalSince1970 * 1000).rounded())
                        return ids.contains { id in
                            guard let parent = visible[id], parent.time == time else { return false }
                            return !im || item.scopeKey.isEmpty || item.scopeKey == parent.chat
                        } ? item : nil
                    }
                default: throw Issue.unavailable
                }
            }
        }
    }

    /// Each fixed projection returns a stable key, epoch milliseconds, direction, title and body.
    /// Query input is always bound, even when it contains SQL punctuation or LIKE metacharacters.
    // Local meeting snapshots may contain projections from a separately revocable source.
    // Hide those rows immediately, even if no new meeting sync has run yet.
    static func meetingFilter(_ source: String, allowed: Set<String>) -> String {
        guard source == "zoom" || source == "tencent-meeting" else { return "" }
        var clause = ""
        for (id,kind,prefix) in [("calendar","calendar_invite","invite-"),("usage","app_usage","usage-")] where !allowed.contains(id) {
            clause += " AND (r.source NOT IN ('zoom-local:default','tencent-meeting:default') OR (r.id NOT LIKE '\(prefix)%' AND COALESCE(json_extract(r.payload,'$.meta.kind'),'') != '\(kind)'))"
        }
        return clause
    }
    // A current page is required to see any of its older observations.
    // Old caches keep working before the next successful Notion sync.
    static func timelineSQL(_ id: String, _ base:String, _ db:OpaquePointer) -> String {
        if ConnectorAccount.provider(id) == "feishu" {
            // Older profiles have no quotes table. A quote is evidence of a
            // forward at the wrapper's time, never a statement by its sender.
            var check: OpaquePointer?
            defer { sqlite3_finalize(check) }
            guard sqlite3_prepare_v2(db, "SELECT 1 FROM quotes LIMIT 0", -1, &check, nil) == SQLITE_OK else { return base }
            return base + """

                UNION ALL
                SELECT 'quote:' || m.id || ':' || q.ref,m.ts,NULL,c.name || ' · 转发引用',q.text
                FROM quotes q JOIN messages m ON m.id=q.wrapper JOIN chats c ON m.chat=c.id
                JOIN account a ON m.mine=(m.sender=a.uid)
                WHERE c.active=1 AND COALESCE(c.error,'')='' AND m.deleted=0 AND m.sender NOT IN ('','unknown')
                  AND m.kind='merge_forward' AND q.kind IN \(feishuKinds) AND q.text<>''
                  AND NOT EXISTS (SELECT 1 FROM messages r WHERE r.id=q.ref AND r.deleted=1)
                """
        }
        guard ConnectorAccount.provider(id) == "notion" else {return base}
        var check:OpaquePointer?
        defer { sqlite3_finalize(check) }
        guard sqlite3_prepare_v2(db,"SELECT 1 FROM notion_edits LIMIT 0",-1,&check,nil)==SQLITE_OK else {return base}
        return """
            SELECT r.source||':'||r.id||'@'||r.stamp,
              CAST(strftime('%s',r.stamp) AS INTEGER)*1000+CAST(substr(strftime('%f',r.stamp),4,3) AS INTEGER),
              NULL,json_extract(r.payload,'$.title'),json_extract(r.payload,'$.body')
            FROM (SELECT * FROM records WHERE source='notion:default'
              UNION ALL SELECT e.* FROM notion_edits e JOIN records now ON now.source=e.source AND now.id=e.id
                WHERE e.source='notion:default' AND now.stamp<>e.stamp
                  AND CASE WHEN json_valid(now.payload) THEN COALESCE(json_extract(now.payload,'$.meta.private'),0)=0 ELSE 0 END
            ) r JOIN state s USING(source) WHERE s.last_ok IS NOT NULL AND s.last_error IS NULL
            AND CASE WHEN json_valid(r.payload) THEN COALESCE(json_extract(r.payload,'$.meta.private'),0)=0
              AND COALESCE(json_extract(r.payload,'$.meta.time_basis'),'')<>'file_mtime' ELSE 0 END
            """
    }
    static func projection(_ source: String, scopeStart: Int = 6, allowed: Set<String> = []) -> (file: String, sql: String)? {
        if let slot = ConnectorAccount(source) {
            guard let base = projection(slot.provider, scopeStart: scopeStart, allowed: allowed) else { return nil }
            return (slot.relative + "/" + base.file, base.sql)
        }
        switch ConnectorCapabilities.cache(for: source) {
        case .none, .wechat: return nil
        case .managed: break
        case .extra:
            if source == "feishu-workspace" {
                return (source+"/snapshot", """
                    SELECT id,ts,mine,title,body FROM events
                    WHERE id NOT IN ('feishu-workspace:ready','feishu-workspace:scope-warning','feishu-workspace:truncation-warning')
                    """)
            }
            return (source+"/snapshot","SELECT id,ts,mine,title,body FROM events")
        case .open(let slug):
            return ("open-connectors/\(slug)/snapshot", "SELECT id,ts,mine,title,body FROM events")
        }
        switch source {
        case "gmail", "imap", "eml", "notion", "calendar", "usage", "zoom", "tencent-meeting":
            let secondary = ["zoom": "zoom-local", "tencent-meeting": "tencent-report"][source] ?? source
            return (
                "connectors/records",
                """
                SELECT r.source || ':' || r.id,
                    CASE WHEN json_extract(payload,'$.meta.time_basis')='file_mtime' THEN NULL
                         ELSE CAST(strftime('%s',r.stamp) AS INTEGER)*1000
                             + CAST(substr(strftime('%f',r.stamp),4,3) AS INTEGER) END,
                    COALESCE(json_extract(payload,'$.meta.mine'),json_extract(payload,'$.meta.sent'),
                             json_extract(payload,'$.meta.from_matches_account')),
                    json_extract(payload,'$.title'),json_extract(payload,'$.body')
                FROM records r JOIN state s USING(source)
                WHERE r.source IN ('\(source):default','\(secondary):default')
                    AND s.last_error IS NULL AND s.last_ok IS NOT NULL AND json_valid(payload)
                    AND COALESCE(json_extract(payload,'$.meta.private'),0)=0 \(meetingFilter(source,allowed:allowed))
                """
            )
        case "feishu":
            return (
                "feishu/messages",
                """
                SELECT m.id,m.ts,m.mine,c.name,m.text
                \(visibleFeishu) AND m.kind IN \(feishuKinds)
                """
            )
        case "just-press-record", "oddot-pulse":
            return (
                source + "/events",
                """
                SELECT l.id,l.ts,CASE WHEN l.speaker IN ('我','本人') THEN 1 ELSE NULL END,
                  l.speaker || ' · ' || l.kind || ' · ' || r.id || ' +' || printf('%.2f',l.start) || 's · ' || r.basis,l.body
                FROM lines l JOIN recordings r ON r.id=l.recording WHERE r.done=1 AND l.ts IS NOT NULL
                """
            )
        case "messages", "whatsapp":
            return (
                source + "/events",
                """
                SELECT chat_id || ':' || id,ts,mine,chat,body FROM events
                WHERE kind='text' AND attachment=0 AND mine IN (0,1)
                """
            )
        case "github":
            return (
                "github/events",
                """
                SELECT e.repo || ':' || e.id,e.ts,e.mine,r.name || ' · ' || e.title,e.body
                FROM events e JOIN repos r ON e.repo=r.id WHERE r.active=1 AND COALESCE(r.error,'')=''
                """
            )
        case "browser":
            return (
                "browser/visits",
                """
                SELECT v.profile || ':' || v.id,ts,NULL,host,title FROM visits v JOIN progress p USING(profile)
                WHERE p.error IS NULL AND COALESCE(remote,0)=0
                """
            )
        case "codex":
            return (
                "codex/refs",
                """
                SELECT id,updated,NULL,oddot_project(cwd),NULL FROM threads
                WHERE host='local' AND subagent=0 AND cwd IS NOT NULL AND history IS NOT NULL
                """
            )
        case "codex-remote":
            return DreamRemoteCodexInputs.projection
        case "claude", "antigravity", "orca":
            return (
                "local_agents/refs",
                """
                SELECT id,updated,NULL,COALESCE(oddot_project(project),'\(source) · 未记录项目'),NULL FROM refs
                WHERE kind='\(source)' AND ready=1
                """
            )
        case "x":
            // An archive's import date and a liked post's publication date are not the
            // date of the like. Only extension-only observations have a reliable first_seen.
            return (
                "x/events",
                """
                SELECT account || ':' || kind || ':' || id,
                    CASE WHEN kind IN ('post','reply') THEN published WHEN source='extension' THEN first_seen END,
                    author=account,
                    CASE WHEN kind IN ('post','reply') THEN kind
                         WHEN source='extension' AND first_seen IS NOT NULL THEN kind || ' · 首次观察'
                         ELSE kind || ' · 未标时' END,body
                FROM events WHERE account=?\(scopeStart) AND kind IN (SELECT value FROM json_each(?\(scopeStart+1)))
                    AND (kind NOT IN ('post','reply') OR author=account)
                """
            )
        default: return nil
        }
    }

    static func scopeValues(_ source: String, root: URL) throws -> [String] {
        guard source == "x" else { return [] }
        struct Scope: Decodable {
            let account: String
            let kinds: [String]
        }
        let file = root.appendingPathComponent("x/settings.json")
        guard let bytes = try? LocalConnector.read(file, max: 131072),
            let scope = try? JSONDecoder().decode(Scope.self, from: bytes),
            scope.account.range(of: #"^[a-z0-9_]{1,15}\z"#, options: .regularExpression) != nil,
            !scope.kinds.isEmpty, Set(scope.kinds).isSubset(of: ["post", "reply", "like", "bookmark", "history"])
        else { throw Issue.unavailable }
        return [scope.account, String(decoding: try JSONEncoder().encode(scope.kinds), as: UTF8.self)]
    }

    // Search and Dreaming must both re-check the live account, open package
    // and pause marker before opening a projection. SQL selection stays fixed.
    static func readableProjection(_ source: String, root: URL, scopeStart: Int = 6, allowed: Set<String> = [],
                                   launchBindings: [String: String]? = nil)
        -> (file: String, sql: String)?
    {
        let fm = FileManager.default
        if source == "wecom", fm.fileExists(atPath: root.appendingPathComponent("wecom/failure").path) { return nil }
        guard ConnectorAccount(source)?.readable(root) != false,
              let projection = projection(source, scopeStart: scopeStart, allowed: allowed),
              let current = WorkSourceScope.bindingStamp(source, root: root),
              launchBindings == nil || launchBindings?[source] == current else { return nil }
        if let feed = ExtraSource.info(source), !feed.installed(root) || feed.receipt(root) == nil { return nil }
        let folder: URL
        if let slug = OpenConnector.slug(fromRuntimeID: source) {
            let base = OpenConnector.baseFolder(root: root)
            folder = OpenConnector.folder(root: root, slug: slug)
            guard (try? base.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                  (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                  OpenConnector.load(slug: slug, root: root)?.receipt != nil else { return nil }
        } else {
            let path = projection.file == "local_agents/refs" ? "local_agents" : ConnectorAccount.folder(source)
            folder = root.appendingPathComponent(path)
        }
        if RecordingSync.isRecordingSource(source), fm.fileExists(atPath: folder.appendingPathComponent("disabled").path) { return nil }
        return fm.fileExists(atPath: folder.appendingPathComponent("paused").path) ? nil : projection
    }

    var allowedDatabases: Set<String> {
        #if ODDOT_MEMORY_TEST
            let disabled = Set<String>()
        #else
            let disabled = Set(UserDefaults.standard.stringArray(forKey: "oddot.connector.disabled.v1") ?? [])
        #endif
        let main = canReadPrivateTasks
        guard !memoryOnly, !mainChat || main else { return [] }
        let current = main ? synced.allowed(sources, root:root) : sources
        lazy var rules = try? ConnectorTiming.load(root)
        return current.subtracting(disabled).filter { source in
            let cache = ConnectorCapabilities.cache(for: source)
            guard cache.permitsQuery(includePrivate: includePrivate),
                  let rules, rules[source]?.enabled != false,
                  source != "orca" || rules[source]?.orcaLink == true else { return false }
            if cache == .wechat { return WeChatSnapshot.permitted(root) }
            let pins = sources.contains(source) ? launchBindings : nil
            guard let projection = Self.readableProjection(source, root: root, launchBindings: pins),
                  (try? Self.scopeValues(source, root: root)) != nil,
                  let path = try? url(projection.file + ".sqlite3") else { return false }
            return FileManager.default.isReadableFile(atPath: path.path)
        }
    }

    private static let sensitive = try! NSRegularExpression(
        pattern:
            #"验证码|校验码|授权码|密码|口令|密钥|敏感内容已隐藏|verification code|\botp\b|pass(word|code|phrase)|bearer\s+\S|private key|(?:token|secret|authorization|api.?key)\s*[:=]|(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA)[\w-]{8,}"#,
        options: [.caseInsensitive])
    // Only test the start of each candidate. Retrying the local part of an
    // email at every character is quadratic on unbroken paragraphs. \G
    // preserves adjacent matches (e.g. a@b.c+d@e.f).
    private static let identifier = try! NSRegularExpression(
        pattern: #"(?:https?://|www\.|file:|mailto:)\S+|(?:\G|(?<![\w+.-]))[\w+.-]+@[\w.-]+\.\w+|\b[a-z0-9_-]{32,}\b"#,
        options: [.caseInsensitive])

    static func excerpt(_ text: String) -> String {
        let cleaned = text.precomposedStringWithCompatibilityMapping.unicodeScalars
            .filter { $0.properties.generalCategory != .format }
        let value = String(cleaned).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let range = NSRange(value.startIndex..., in: value)
        if sensitive.firstMatch(in: value, range: range) != nil { return "[redacted]" }
        return identifier.stringByReplacingMatches(in: value, range: range, withTemplate: "…")
    }

    func database(_ args: Arguments) throws -> Object {
        guard let source = args.values["source"] as? String else { throw Issue.invalidArguments }
        let chat = (args.values["chat"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !args.query.isEmpty || args.day != nil || (source == "wechat" && !chat.isEmpty),
            source == "wechat" || (args.values["chat"] == nil && args.values["chat_type"] == nil)
        else { throw Issue.invalidArguments }
        if source == "wechat" {
            guard allowedDatabases.contains(source) else { throw Issue.unavailable }
            return try wechatSearch(args)
        }
        let allowed = allowedDatabases
        guard allowed.contains(source), let projection = Self.projection(source, allowed: allowed)
        else { throw Issue.unavailable }
        return try Self.withCache(root: root, file: projection.file) { db in
            try query(db, projection: projection, args: args)
        }
    }

    /// Both interactive search and Dreaming use the same fixed paths, SQLite flags and projection.
    static func withCache<T>(root: URL, file: String, body: (OpaquePointer) throws -> T) throws -> T {
        if file == DreamRemoteCodexInputs.file {
            return try DreamRemoteCodexInputs.withStore(root: root, body: body)
        }
        // Foundation shortens /private/var to /var. SQLite NOFOLLOW correctly rejects
        // that alias, so resolve the root once and append only our fixed relative name.
        guard let absolute = realpath(root.path, nil) else { throw Issue.unavailable }
        defer { free(absolute) }
        let rootPath = String(cString: absolute)
        // Verify every intermediate directory component under root is a real directory (no symlinks).
        let parts = file.split(separator: "/").map(String.init)
        if parts.count > 1 {
            var current = rootPath
            for dirPart in parts.dropLast() {
                current += "/" + dirPart
                var st = stat()
                guard lstat(current, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
                    throw Issue.unavailable
                }
            }
        }
        let path = rootPath + "/" + file + ".sqlite3"
        return try withReadOnlyDatabase(path: path, indexOnly: file.hasSuffix("/refs"), body: body)
    }

    static func withReadOnlyDatabase<T>(
        path: String, indexOnly: Bool = false, body: (OpaquePointer) throws -> T
    ) throws -> T {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(path, &connection, flags, nil) == SQLITE_OK, let db = connection else {
            throw Issue.unavailable
        }
        sqlite3_busy_timeout(db, 300)
        guard
            sqlite3_exec(
                db, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; PRAGMA temp_store=MEMORY", nil, nil, nil)
                == SQLITE_OK
        else { throw Issue.unavailable }

        if indexOnly {
            // Only the project name participates in the search and result. Never expose
            // workspace paths, conversation locators or the contents of external logs.
            let options = SQLITE_UTF8 | SQLITE_DETERMINISTIC | SQLITE_DIRECTONLY
            let registered = sqlite3_create_function_v2(
                db, "oddot_project", 1, options, nil,
                { context, _, inputs in
                    guard let value = inputs?[0], let path = sqlite3_value_text(value),
                        let leaf = String(cString: path).split(separator: "/").last
                    else {
                        sqlite3_result_null(context)
                        return
                    }
                    sqlite3_result_text(
                        context, String(leaf), -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }, nil, nil, nil)
            guard registered == SQLITE_OK else { throw Issue.unavailable }
        }

        return try body(db)
    }

    private func query(_ db: OpaquePointer, projection: (file: String, sql: String), args: Arguments) throws -> Object
    {
        guard let source = args.values["source"] as? String else { throw Issue.invalidArguments }
        let indexOnly = projection.file.hasSuffix("/refs")
        var projectionSQL = Self.timelineSQL(source, projection.sql, db)
        var bindings = try Self.scopeValues(source, root: root)
        let media = try MediaQueueStore.committedResults(root: root, source: source, start: args.day?.start ?? .distantPast,
                                                        end: args.day?.end ?? .distantFuture, matching: args.query,
                                                        limit: args.offset + args.limit + 1)
        if !media.isEmpty {
            // Union before LIMIT/OFFSET so native and extracted hits share a
            // single chronological page and the same opaque Dreaming refs.
            let rows = media.map { item -> [Any] in
                return [item.key, Int64((item.messageDate.timeIntervalSince1970 * 1000).rounded()),
                        item.mine.map { $0 ? 1 : 0 } as Any? ?? NSNull(), item.title, item.extractedText]
            }
            projectionSQL += """

                UNION ALL SELECT json_extract(value,'$[0]'),json_extract(value,'$[1]'),json_extract(value,'$[2]'),
                                 json_extract(value,'$[3]'),json_extract(value,'$[4]') FROM json_each(?\(6 + bindings.count))
                """
            bindings.append(String(decoding: try JSONSerialization.data(withJSONObject: rows), as: UTF8.self))
        }
        let sql = """
            WITH data(key,ms,mine,title,body) AS (\(projectionSQL))
            SELECT key,ms,mine,substr(title,1,140),
                   substr(body,max(1,instr(lower(body),lower(?1))-48),280)
            FROM data
            WHERE (?2 IS NULL OR (ms>=?2 AND ms<?3))
                AND (?1='' OR instr(lower(title),lower(?1))>0 OR instr(lower(body),lower(?1))>0)
            ORDER BY ms DESC, key ASC LIMIT ?4 OFFSET ?5
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement,
            sqlite3_stmt_readonly(stmt) == 1,
            sqlite3_bind_text(stmt, 1, args.query, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                == SQLITE_OK,
            sqlite3_bind_int64(stmt, 4, Int64(args.limit + 1)) == SQLITE_OK,
            sqlite3_bind_int64(stmt, 5, Int64(args.offset)) == SQLITE_OK
        else { throw Issue.unavailable }
        for (i, value) in bindings.enumerated() {
            guard
                sqlite3_bind_text(stmt, 6 + Int32(i), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    == SQLITE_OK
            else { throw Issue.unavailable }
        }
        if let day = args.day {
            guard sqlite3_bind_int64(stmt, 2, Int64(day.start.timeIntervalSince1970 * 1000)) == SQLITE_OK,
                sqlite3_bind_int64(stmt, 3, Int64(day.end.timeIntervalSince1970 * 1000)) == SQLITE_OK
            else { throw Issue.unavailable }
        }
        func text(_ i: Int32) -> String {
            guard let value = sqlite3_column_text(stmt, i) else { return "" }
            return String(
                decoding: UnsafeBufferPointer(start: value, count: Int(sqlite3_column_bytes(stmt, i))), as: UTF8.self)
        }

        // Stop a broad search without blocking the next MCP request indefinitely.
        var expiry = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
        return try withUnsafePointer(to: &expiry) { deadline in
            sqlite3_progress_handler(
                db, 4096,
                { context in
                    guard let context else { return 1 }
                    return DispatchTime.now().uptimeNanoseconds >= context.load(as: UInt64.self) ? 1 : 0
                }, UnsafeMutableRawPointer(mutating: deadline))
            defer { sqlite3_progress_handler(db, 0, nil, nil) }
            var rows: [Object] = []
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_DONE:
                    var result = args.page(rows)
                    result["source"] = source
                    result["cached"] = true
                    if indexOnly { result["reference_only"] = true }
                    return result
                case SQLITE_ROW:
                    var item: Object = [
                        "ref": DreamInputs.reference(source, text(0)),
                        "title": Self.excerpt(text(3)), "excerpt": Self.excerpt(text(4)),
                    ]
                    if sqlite3_column_type(stmt, 1) == SQLITE_INTEGER {
                        item["date"] = Self.iso(
                            Date(timeIntervalSince1970: Double(sqlite3_column_int64(stmt, 1)) / 1000))
                    }
                    if sqlite3_column_type(stmt, 2) == SQLITE_INTEGER {
                        item["mine"] = sqlite3_column_int(stmt, 2) == 1
                    }
                    rows.append(item)
                case SQLITE_INTERRUPT: throw Issue.timeout
                default: throw Issue.unavailable
                }
            }
        }
    }
}
