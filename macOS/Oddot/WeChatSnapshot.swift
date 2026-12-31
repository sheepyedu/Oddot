import CryptoKit
import Foundation
import SQLite3

#if ODDOT_ZSTD
    @_silgen_name("ZSTD_decompress") private func unpackZstd(
        _ output: UnsafeMutableRawPointer?, _ capacity: Int,
        _ input: UnsafeRawPointer?, _ length: Int
    ) -> Int
#endif

/// Only the reader's existing plaintext export. The bundled rich-message helper
/// receives scoped rows, never a live container, network address or credential.
enum WeChatSnapshot {
    typealias ErrorCode = MemoryTools.Issue
    // AppMsg subtypes occupy the upper word. Use the same set for all scoped scans.
    private static let supported = "(local_type & 4294967295) IN (1,3,34,42,43,48,49,62)"
    private static let privateID = try! NSRegularExpression(
        pattern: #"[a-z0-9_-]+@chatroom|(?:wxid_|gh_)[a-z0-9_-]+|(?:aeskey|cdn\w*url|cookie|signature)\s*[:=]\s*\S+"#,
        options: [.caseInsensitive])
    private static func clean(_ text: String) -> String {
        let value = MemoryTools.excerpt(text)
        return privateID.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "…")
    }

    static func marker(_ root: URL) -> URL { root.appendingPathComponent("wechat/dreaming-v1") }
    static func permitted(_ root: URL) -> Bool {
        guard let grant = try? LocalConnector.read(marker(root), max: 128),
            (try? WeChatImportScope.load(root)) != nil,
            let package = try? WeChatPackage(WeChatPackage.path(root)),
            grant == Data(package.digest.utf8),
            !FileManager.default.fileExists(atPath: root.appendingPathComponent("wechat/paused").path)
        else { return false }
        return true
    }
    static func configure(_ root: URL, enabled: Bool) throws {
        let url = marker(root)
        let fm = FileManager.default
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path == url.deletingLastPathComponent().path,
            url.resolvingSymlinksInPath().path == url.path
        else { throw ErrorCode.unavailable }
        if !enabled {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            return
        }
        let package = try WeChatPackage(WeChatPackage.path(root))
        let source = try directory(root)
        guard !source.files.isEmpty else { throw ErrorCode.unavailable }
        let data = Data(package.digest.utf8)
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func directory(_ root: URL) throws -> (contacts: URL, files: [URL]) {
        let base: URL
        if root.path == ConnectorBridge.home.path {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let envDir = ProcessInfo.processInfo.environment["ODDOT_WECHAT_DECRYPTED_DIR"]
                .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            let candidates = [
                envDir,
                home.appendingPathComponent(".local/share/oddot-wechat-bridge/decrypted"),
                home.appendingPathComponent(".local/share/wechat-mcp/decrypted"),
            ].compactMap { $0 }
            base = candidates.first {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("message").path)
            } ?? home.appendingPathComponent(".local/share/oddot-wechat-bridge/decrypted")
        } else {
            // Never read the logged-in user's files when executing a sandboxed replay.
            // Canonicalize the profile itself (/var is an OS alias for /private/var).
            // SQLite still rejects symlinks below this profile, including snapshot files.
            guard let path = realpath(root.path, nil) else { throw ErrorCode.unavailable }
            defer { free(path) }
            base = URL(fileURLWithPath: String(cString: path), isDirectory: true).appendingPathComponent(
                "wechat/snapshot")
        }
        let messages = base.appendingPathComponent("message")
        func literal(_ url: URL) -> Bool {
            guard let path = realpath(url.path, nil) else { return false }
            defer { free(path) }
            return String(cString: path) == url.path
        }
        guard literal(messages) else { throw ErrorCode.unavailable }
        let files = try FileManager.default.contentsOfDirectory(at: messages, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.wholeMatch(of: #/message_[0-9]+\.db/#) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let contact = base.appendingPathComponent("contact/contact.db")
        guard !files.isEmpty, files.count <= 128 else { throw ErrorCode.unavailable }
        for f in files + [contact] {
            let info = try f.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                literal(f)
            else { throw ErrorCode.unavailable }
        }
        return (contact, files)
    }

    private static func scan(
        _ db: OpaquePointer, _ sql: String, _ times: [Int64] = [], each: (OpaquePointer) throws -> Void
    ) throws {
        var q: OpaquePointer?
        defer { sqlite3_finalize(q) }
        guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK, let s = q, sqlite3_stmt_readonly(s) == 1 else {
            throw ErrorCode.unavailable
        }
        for (i, t) in times.enumerated() {
            guard sqlite3_bind_int64(s, Int32(i + 1), t) == SQLITE_OK else { throw ErrorCode.unavailable }
        }
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(s) {
            case SQLITE_DONE: return
            case SQLITE_ROW: try each(s)
            default: throw ErrorCode.unavailable
            }
        }
    }
    private static func text(_ s: OpaquePointer, _ i: Int32) -> String {
        guard let p = sqlite3_column_text(s, i) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: p, count: Int(sqlite3_column_bytes(s, i))), as: UTF8.self)
    }
    private static func content(_ s: OpaquePointer, _ index: Int32 = 4) throws -> String {
        let n = Int(sqlite3_column_bytes(s, index))
        guard n > 0, n <= 4 * 1024 * 1024 else { return "" }
        if sqlite3_column_type(s, index) == SQLITE_TEXT { return text(s, index) }
        guard let bytes = sqlite3_column_blob(s, index) else { return "" }
        if n >= 4, bytes.loadUnaligned(as: UInt32.self) == 0xFD2F_B528 {
            #if ODDOT_ZSTD
                var output = [UInt8](repeating: 0, count: 1024 * 1024)
                let length = output.withUnsafeMutableBytes { unpackZstd($0.baseAddress, $0.count, bytes, n) }
                guard length >= 0 && length <= output.count else { throw ErrorCode.unavailable }
                return String(decoding: output.prefix(length), as: UTF8.self)
            #else
                throw ErrorCode.unavailable
            #endif
        }
        return String(bytes: UnsafeRawBufferPointer(start: bytes, count: n), encoding: .utf8) ?? ""
    }
    private struct Directory {
        var names = [String: String]()
        var groups = Set<String>()
        var aliases = [String: Set<String>]()
        func display(_ id: String) -> String {
            if id == "filehelper" { return "文件传输助手" }
            return names[id] ?? (id.hasSuffix("@chatroom") ? "微信群聊" : "微信联系人")
        }
    }
    private static func names(_ url: URL) throws -> Directory {
        try MemoryTools.withReadOnlyDatabase(path: url.path) { db in
            var people = Directory()
            try scan(db, "SELECT username,remark,nick_name FROM contact WHERE delete_flag=0 AND verify_flag=0") { s in
                let id = text(s, 0)
                guard !id.isEmpty, !id.hasPrefix("gh_") else { return }
                let labels = [text(s, 1), text(s, 2)].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0 != id && !$0.hasPrefix("wxid_") && !$0.contains("@chatroom") }
                if let value = labels.first { people.names[id] = String(clean(value).prefix(100)) }
                if id.hasSuffix("@chatroom") {
                    people.groups.insert(id)
                } else {
                    for label in labels { people.aliases[label, default: []].insert(id) }
                }
            }
            return people
        }
    }
    static func table(_ peer: String) -> String {
        // A table naming convention in the existing export, never an authentication decision.
        "Msg_" + Insecure.MD5.hash(data: Data(peer.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func tables(_ db: OpaquePointer, people: Directory, scope: WeChatImportScope) throws -> [String: String] {
        let selection = MediaQueueStore.ChatSelection(scope)
        var names = Set<String>()
        try scan(db, "SELECT name FROM sqlite_master WHERE type='table' AND name GLOB 'Msg_*'") { s in
            let name = text(s, 0)
            if name.wholeMatch(of: #/Msg_[a-f0-9]{32}/#) != nil { names.insert(name) }
        }
        var result = [String: String]()
        try scan(db, "SELECT user_name FROM Name2Id WHERE is_session=1") { s in
            let peer = text(s, 0)
            let group = peer.hasSuffix("@chatroom")
            guard !peer.isEmpty, !peer.hasPrefix("gh_"),
                  group || people.names[peer] != nil || peer == "filehelper",
                  let chat = MediaQueueStore.ChatKey(peer, native: true), selection.includes(chat) else { return }
            let key = table(peer)
            if names.contains(key) { result[peer] = key }
        }
        return result
    }

    /// Check opaque references without decoding the message or scheduling work.
    /// Only use table names discovered from the authorized snapshot, never from
    /// a queue row. A server ID alone is not proof of a chat or attachment.
    static func mediaParents(root: URL) throws -> ([MediaCommittedResult]) throws -> [MediaCommittedResult] {
        guard permitted(root) else { return { _ in [] } }
        let scope = try WeChatImportScope.load(root)
        let dir = try directory(root)
        let people = try names(dir.contacts)
        var shards = [(URL, [String: String])]()
        for file in dir.files {
            let selected = try MemoryTools.withReadOnlyDatabase(path: file.path) {
                try tables($0, people: people, scope: scope)
            }
            shards.append((file, selected))
        }
        return { items in
            var byPeer = [String: [MediaCommittedResult]]()
            for item in items {
                guard let key = MediaQueueStore.ChatKey(item.scopeKey, native: true) else { continue }
                let peer = String(key.identity.dropFirst(3))
                byPeer[peer, default: []].append(item)
            }
            var valid = Set<String>()
            for (file, selected) in shards where !Set(byPeer.keys).isDisjoint(with: selected.keys) {
                try MemoryTools.withReadOnlyDatabase(path: file.path) { db in
                    for (peer, rows) in byPeer {
                        guard let t = selected[peer] else { continue }
                        let serverPrefix = t + ":s", localPrefix = t + ":" + file.lastPathComponent + ":l"
                        var server = [Int64](), local = [Int64]()
                        for row in rows {
                            let ref = row.sourceRef
                            if ref.hasPrefix(serverPrefix), let id = Int64(ref.dropFirst(serverPrefix.count)), id != 0 {
                                server.append(id)
                            } else if ref.hasPrefix(localPrefix), let id = Int64(ref.dropFirst(localPrefix.count)) {
                                local.append(id)
                            }
                        }
                        guard !server.isEmpty || !local.isEmpty else { continue }
                        func list(_ ids: [Int64]) -> String { ids.map { _ in "?" }.joined(separator: ",") }
                        let sql = """
                            SELECT local_id,server_id,create_time,(local_type & 4294967295) FROM \(t)
                            WHERE server_id IN (\(list(server))) OR
                                (coalesce(server_id,0)=0 AND local_id IN (\(list(local))))
                            """
                        try scan(db, sql, server + local) { s in
                            let sid = sqlite3_column_int64(s, 1)
                            let ref = sid == 0 ? localPrefix + String(sqlite3_column_int64(s, 0)) : serverPrefix + String(sid)
                            let time = Date(timeIntervalSince1970: sqlite3_column_double(s, 2))
                            let type = sqlite3_column_int64(s, 3)
                            for item in rows where item.sourceRef == ref && item.messageDate == time {
                                switch (type, item.pack) {
                                case (3, "ocr"), (34, "transcribe"), (43, "frames"), (62, "frames"),
                                     (49, "document"):
                                    valid.insert(item.key)
                                default: break
                                }
                            }
                        }
                    }
                }
            }
            guard try WeChatImportScope.load(root) == scope, permitted(root) else { return [] }
            return items.filter { valid.contains($0.key) }
        }
    }

    /// Let the user change an existing selection without reading message bodies
    /// or requiring the separate Dreaming grant.
    static func conversations(root: URL) throws -> [WeChatConversation] {
        _ = try WeChatPackage(WeChatPackage.path(root))
        let dir = try directory(root)
        let people = try names(dir.contacts)
        var ids = Set<String>()
        for file in dir.files {
            try MemoryTools.withReadOnlyDatabase(path: file.path) { db in
                ids.formUnion(try tables(db, people: people, scope: .init()).keys)
            }
        }
        return ids.map { WeChatConversation(id: $0, name: people.display($0),
                                            kind: $0.hasSuffix("@chatroom") ? .group : .direct) }
    }

    /// A stable account is the one sender common to different private conversations.
    /// Until confirmed, unknown senders are never asserted to be the owner.
    private static func owner(_ db: OpaquePointer, _ conversations: [String: String], _ people: Directory) throws
        -> String?
    {
        var counts = [String: Int]()
        for peer in conversations.keys.sorted() where !peer.contains("@") && people.names[peer] != nil {
            guard let table = conversations[peer] else { continue }
            try scan(
                db,
                "SELECT DISTINCT n.user_name FROM \(table) m JOIN Name2Id n ON n.rowid=m.real_sender_id WHERE \(supported)"
            ) { s in
                let sender = text(s, 0)
                if sender != peer && !sender.isEmpty { counts[sender, default: 0] += 1 }
            }
            if counts.count > 1 { return nil }
            if let first = counts.first, first.value >= 4 { return first.key }
        }
        return counts.count == 1 && (counts.first?.value ?? 0) >= 2 ? counts.first?.key : nil
    }

    struct Message {
        let key: String, title: String, date: Date, mine: Bool?
        var body: String
        let chat: String, sender: String
    }
    static func read(
        root: URL, start: Date, end: Date, matching query: String? = nil, chat: String = "", chatType: String? = nil,
        changedTables: Set<String>? = nil, referencesOnly: Bool = false, includeCachedText: Bool = true,
        consume: (Message) throws -> Void
    ) throws {
        guard permitted(root) else { throw ErrorCode.unavailable }
        try scanMessages(
            root: root, start: start, end: end, matching: query, chat: chat, chatType: chatType,
            changedTables: changedTables, referencesOnly: referencesOnly, requiresGrant: true,
            includeCachedText: includeCachedText, consume: consume)
        guard permitted(root) else { throw ErrorCode.unavailable }
    }

    /// Local search in the imported connector never triggers upstream refresh. A
    /// search does not grant AI access, and its results never enter a transcript.
    static func searchLocal(_ term: String, root: URL) throws -> [WeChatQuery.Hit] {
        guard WeChatQuery.keyword(term) != nil, (try? WeChatPackage(WeChatPackage.path(root))) != nil
        else { throw WeChatQuery.Failure.unavailable }
        var selected = [Message]()
        try scanMessages(root: root, start: Date(timeIntervalSince1970: 0), end: Date(), matching: term) { item in
            guard item.body.localizedCaseInsensitiveContains(term) else { return }
            selected.append(item)
            selected.sort { $0.date == $1.date ? $0.key < $1.key : $0.date > $1.date }
            if selected.count > 10 { selected.removeLast() }
        }
        return selected.map { item in
            let found = item.body.range(of: term, options: .caseInsensitive)
            let begin =
                found.flatMap { item.body.index($0.lowerBound, offsetBy: -50, limitedBy: item.body.startIndex) }
                ?? item.body.startIndex
            return WeChatQuery.Hit(
                time: Int(item.date.timeIntervalSince1970), chat: MemoryTools.excerpt(item.chat),
                sender: MemoryTools.excerpt(item.sender),
                body: MemoryTools.excerpt(String(item.body[begin...].prefix(240))), mine: item.mine)
        }
    }
    private static func scanMessages(
        root: URL, start: Date, end: Date, matching query: String?, chat: String = "", chatType: String? = nil,
        changedTables: Set<String>? = nil, referencesOnly: Bool = false, requiresGrant: Bool = false,
        includeCachedText: Bool = true, consume: (Message) throws -> Void
    ) throws {
        guard start < end else { throw ErrorCode.unavailable }
        let scope = try WeChatImportScope.load(root)
        let dir = try directory(root)
        let people = try names(dir.contacts)
        let bounds = [Int64(ceil(start.timeIntervalSince1970)), Int64(ceil(end.timeIntervalSince1970))]
        var ids = Set<String>()
        let media = !referencesOnly && MediaQueueStore.isMultimodalEnabled(source: "wechat", root: root)
        let packs = media ? MediaQueueStore.installedPacks(root: root) : []
        var pending = [(message: Message, raw: [String: Any], locator: WeChatMediaJob.Locator)]()
        var bytes = 0
        func emit(_ row: Message) throws {
            guard !row.body.isEmpty || referencesOnly else { return }
            if let query, !query.isEmpty, !row.title.localizedCaseInsensitiveContains(query),
                !row.body.localizedCaseInsensitiveContains(query) { return }
            try consume(row)
        }
        func flush() throws {
            guard !pending.isEmpty else { return }
            try Task.checkCancellation()
            guard try WeChatImportScope.load(root) == scope, !requiresGrant || permitted(root)
            else { throw ErrorCode.unavailable }
            let enabled = media && MediaQueueStore.isMultimodalEnabled(source: "wechat", root: root)
            let cached = enabled && includeCachedText ? MediaQueueStore.cachedText(root: root, source: "wechat",
                                                               refs: pending.map { $0.message.key }, scope: scope) : [:]
            // Only parse embedded transcripts, captions, quotes and labels. No
            // locator or media budget is ever given to the synchronous reader.
            let batch = pending.map { ["message": $0.raw, "ref": NSNull()] as [String: Any] }
            let data = try WeChatQuery.project(["batch": batch, "seconds": 0], timeout: 5)
            let bodies = try JSONDecoder().decode([String].self, from: data)
            guard bodies.count == pending.count else { throw ErrorCode.unavailable }
            var jobs = [WeChatMediaJob]()
            for (pair, body) in zip(pending, bodies) {
                try Task.checkCancellation()
                var message = pair.message
                message.body = body
                if let text = cached[message.key] {
                    // Dreaming and database_search use independent evidence refs.
                    if includeCachedText { message.body += " · " + clean(text) }
                }
                if enabled && !packs.isEmpty {
                    let kind: String, pack: String
                    switch pair.locator.local_type {
                    case 3: (kind, pack) = ("image", "ocr")
                    case 34: (kind, pack) = ("audio", "transcribe")
                    case 43, 62: (kind, pack) = ("video", "frames")
                    case 49 where body.hasPrefix("[文件]"): (kind, pack) = ("file", "document")
                    default: try emit(message); continue
                    }
                    guard packs.contains(pack) else { try emit(message); continue }
                    let locator = pair.locator
                    let direct = locator.peer.hasSuffix("@chatroom") ? nil : DreamInputs.reference("wechat-peer", locator.table)
                    jobs.append(WeChatMediaJob(sourceRef: message.key, pack: pack, mediaKind: kind, locator: locator,
                                               chatTitle: message.chat, sender: message.sender, mine: message.mine,
                                               directKey: direct))
                }
                try emit(message)
            }
            if !jobs.isEmpty, try WeChatImportScope.load(root) == scope, !requiresGrant || permitted(root),
               MediaQueueStore.isMultimodalEnabled(source: "wechat", root: root) {
                // A queue storage problem must not hide the original message.
                do {
                    try MediaQueueStore.enqueueWeChatMedia(root: root, jobs: jobs)
                } catch is CancellationError { throw CancellationError() } catch {}
            }
            pending.removeAll(keepingCapacity: true)
            bytes = 0
        }
        for file in dir.files {
            try MemoryTools.withReadOnlyDatabase(path: file.path) { db in
                let keys = try tables(db, people: people, scope: scope)
                let mine = try owner(db, keys, people)
                for (peer, t) in keys.sorted(by: { $0.value < $1.value }) {
                    if let changedTables, !changedTables.contains(tableKey(file, t)) { continue }
                    let group = peer.hasSuffix("@chatroom")
                    if let chatType, (chatType == "group") != group { continue }
                    let label = people.display(peer)
                    if !chat.isEmpty && !label.localizedCaseInsensitiveContains(chat)
                        && people.aliases[chat]?.contains(peer) != true
                    {
                        continue
                    }
                    var columns = Set<String>()
                    if !referencesOnly {
                        try scan(db, "PRAGMA table_info(\(t))") { columns.insert(text($0, 1)) }
                    }
                    let primary = referencesOnly ? "NULL" : "m.message_content"
                    let compressed = columns.contains("compress_content") ? "m.compress_content" : "NULL"
                    let packed = columns.contains("packed_info_data") ? "m.packed_info_data" : "NULL"
                    let sql = """
                        SELECT m.local_id,m.server_id,m.create_time,n.user_name,\(primary),m.local_type,
                               \(compressed),CASE WHEN m.local_type=34 THEN \(packed) END
                        FROM \(t) m LEFT JOIN Name2Id n ON m.real_sender_id=n.rowid
                        WHERE \(supported) AND m.create_time>=?1 AND m.create_time<?2
                        ORDER BY m.local_id
                        """
                    try scan(db, sql, bounds) { s in
                        let local = sqlite3_column_int64(s, 0), sid = sqlite3_column_int64(s, 1)
                        let key = t + ":" + (sid != 0 ? "s\(sid)" : file.lastPathComponent + ":l\(local)")
                        guard ids.insert(key).inserted else { return }
                        let timestamp = sqlite3_column_int64(s, 2)
                        let sender = text(s, 3)
                        let fromMe: Bool? =
                            sender.isEmpty ? nil : (mine.map { $0 == sender } ?? (sender == peer ? false : nil))
                        let name = fromMe == true ? "我" : people.display(sender)
                        let title = (group ? "群聊 · " : "单聊 · ") + label + " · " + name
                        var message = Message(key: key, title: title, date: Date(timeIntervalSince1970: Double(timestamp)),
                                              mine: fromMe, body: "", chat: label, sender: name)
                        if referencesOnly { try emit(message); return }
                        let type = sqlite3_column_int64(s, 5) & 0xffff_ffff
                        var body = (try? content(s, 6)) ?? ""
                        if body.isEmpty { body = (try? content(s)) ?? "" }
                        if group, let range = body.range(of: ":\n"), body[..<range.lowerBound] == sender[...] {
                            body = String(body[range.upperBound...])
                        }
                        if type == 1 {
                            if let query, !query.isEmpty, !title.localizedCaseInsensitiveContains(query),
                                !body.localizedCaseInsensitiveContains(query) { return }
                            message.body = clean(body)
                            try emit(message)
                            return
                        }
                        if body.utf8.count > 256 * 1024 { body = "" }
                        var raw: [String: Any] = ["local_type": type, "content": body]
                        let size = Int(sqlite3_column_bytes(s, 7))
                        if size > 0, size <= 64 * 1024, let blob = sqlite3_column_blob(s, 7) {
                            raw["packed"] = Data(bytes: blob, count: size).base64EncodedString()
                            bytes += size
                        }
                        let locator = WeChatMediaJob.Locator(
                            base: file.deletingLastPathComponent().deletingLastPathComponent().path,
                            shard: file.lastPathComponent, table: t, peer: peer, server: sid, local: local, time: timestamp,
                            local_type: type)
                        pending.append((message, raw, locator))
                        bytes += body.utf8.count
                        if pending.count >= 512 || bytes >= 2 * 1024 * 1024 { try flush() }
                    }
                }
            }
        }
        try flush()
        guard try WeChatImportScope.load(root) == scope else { throw ErrorCode.unavailable }
    }

    /// Count supported message metadata from the authorized chats only.
    static func messageHours(root: URL, day: DateInterval, calendar: Calendar) throws -> [Int] {
        guard permitted(root) else { throw ErrorCode.unavailable }
        let scope = try WeChatImportScope.load(root)
        let dir = try directory(root)
        let people = try names(dir.contacts)
        let bounds = [Int64(ceil(day.start.timeIntervalSince1970)), Int64(ceil(day.end.timeIntervalSince1970))]
        var seen = Set<String>()
        var totals = Array(repeating: 0, count: 24)
        for file in dir.files {
            try Task.checkCancellation()
            try MemoryTools.withReadOnlyDatabase(path: file.path) { db in
                for t in try tables(db, people: people, scope: scope).values {
                    let sql = """
                        SELECT m.local_id,m.server_id,m.create_time
                        FROM \(t) m
                        WHERE \(supported) AND m.create_time>=?1 AND m.create_time<?2
                        """
                    try scan(db, sql, bounds) { s in
                        let server = sqlite3_column_int64(s, 1)
                        let key = t + ":" + (server != 0 ? "s\(server)" : file.lastPathComponent + ":l\(sqlite3_column_int64(s,0))")
                        guard seen.insert(key).inserted else { return }
                        let stamp = Date(timeIntervalSince1970: Double(sqlite3_column_int64(s, 2)))
                        let hour = calendar.component(.hour, from: stamp)
                        if totals.indices.contains(hour) { totals[hour] += 1 }
                    }
                }
            }
        }
        guard permitted(root), try WeChatImportScope.load(root) == scope else { throw ErrorCode.unavailable }
        return totals
    }

    // A newly imported chat can be years older than the newest message.
    // Fold the scoped table counts into the existing metadata scan, so a
    // regular refresh need not decode the entire message archive again.
    struct Inventory: Sendable {
        var latest: Date?
        var tables: [String: String]
        let revision: String
    }

    private static func tableKey(_ file: URL, _ table: String) -> String {
        DreamInputs.reference("wechat-table", file.lastPathComponent + "/" + table)
    }

    static func latestText(_ root: URL) throws -> Date? { try inventory(root).latest }

    static func inventory(_ root: URL) throws -> Inventory {
        guard permitted(root) else { throw ErrorCode.unavailable }
        let scope = try WeChatImportScope.load(root)
        let dir = try directory(root)
        let people = try names(dir.contacts)
        var last: Int64 = 0
        var versions = [String: String]()
        let until = Int64(Date().timeIntervalSince1970) + 1
        for file in dir.files {
            try MemoryTools.withReadOnlyDatabase(path: file.path) { db in
                for t in try tables(db, people: people, scope: scope).values {
                    try scan(
                        db, "SELECT MAX(create_time),COUNT(*),MAX(local_id),MIN(create_time) FROM \(t) WHERE \(supported) AND create_time<?1",
                        [until]
                    ) { s in
                        last = max(last, sqlite3_column_int64(s, 0))
                        let metadata = (0...3).map { String(sqlite3_column_int64(s, Int32($0))) }
                        versions[tableKey(file, t)] = DreamInputs.reference("wechat-version", metadata.joined(separator: "/"))
                    }
                }
            }
        }
        guard permitted(root), try WeChatImportScope.load(root) == scope else { throw ErrorCode.unavailable }
        let stamps = versions.keys.sorted().map { $0 + versions[$0]! }.joined()
        return Inventory(latest: last > 0 ? Date(timeIntervalSince1970: Double(last)) : nil,
                         tables: versions, revision: DreamInputs.reference("wechat-import", stamps))
    }
    // A display name may contain decorative punctuation, emoji and spaces.
    // Require full normalized equality on both sides, never a substring match.
    static func identityLabel(_ value: String) -> String {
        let plain = value.precomposedStringWithCompatibilityMapping.lowercased()
        let label = String(plain.filter { $0.isNumber || $0.isLetter })
        return label.count >= 2 ? label : plain
    }
    static func recent(root: URL, names requests: [String: String], at now: Date) throws -> [String: Int] {
        guard permitted(root) else { throw ErrorCode.unavailable }
        let scope = try WeChatImportScope.load(root)
        let dir = try directory(root)
        let book = try names(dir.contacts)
        var selected = [String: String]()
        var aliases = [String: Set<String>]()
        for (label, ids) in book.aliases {
            let key = identityLabel(label)
            if !key.isEmpty { aliases[key, default: []].formUnion(ids) }
        }
        let requested = Dictionary(grouping: requests.keys, by: { identityLabel(requests[$0] ?? "") })
        for (key, ids) in requested where ids.count == 1 {
            if let peers = aliases[key], peers.count == 1, let peer = peers.first { selected[ids[0]] = peer }
        }
        let assignments = Dictionary(grouping: selected.keys, by: { selected[$0] ?? "" })
        selected = selected.filter { assignments[$0.value]?.count == 1 }
        var counts = [String: Int]()
        let period = [Int64(ceil(now.timeIntervalSince1970 - 30 * 86400)), Int64(ceil(now.timeIntervalSince1970))]
        for file in dir.files {
            try MemoryTools.withReadOnlyDatabase(path: file.path) { db in
                let valid = try tables(db, people: book, scope: scope)
                for (id, peer) in selected {
                    guard let t = valid[peer] else { continue }
                    try scan(
                        db,
                        "SELECT COUNT(*) FROM \(t) WHERE create_time>=?1 AND create_time<?2 AND local_type NOT IN (10000,10002)",
                        period
                    ) { s in
                        counts[id, default: 0] += Int(sqlite3_column_int64(s, 0))
                    }
                }
            }
        }
        guard permitted(root), try WeChatImportScope.load(root) == scope else { throw ErrorCode.unavailable }
        return counts
    }
}

extension MemoryTools {
    func wechatSearch(_ args: Arguments) throws -> Object {
        let from = args.day?.start ?? Date(timeIntervalSince1970: 0)
        let to = args.day?.end ?? Date()
        let budget = args.offset + args.limit + 1
        guard budget <= 100_100 else { throw Issue.invalidArguments }
        var hits = [WeChatSnapshot.Message]()
        func newest(_ a: WeChatSnapshot.Message, _ b: WeChatSnapshot.Message) -> Bool {
            a.date == b.date ? a.key < b.key : a.date > b.date
        }
        let chat = (args.values["chat"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let type = args.values["chat_type"] as? String
        func add(_ row: WeChatSnapshot.Message) {
            hits.append(row)
            if hits.count >= max(budget * 2, 512) {
                hits.sort(by: newest)
                hits.removeSubrange(budget...)
            }
        }
        try WeChatSnapshot.read(root: root, start: from, end: to, matching: args.query, chat: chat,
                                chatType: type, includeCachedText: false, consume: add)
        for item in try MediaQueueStore.committedResults(root: root, source: "wechat", start: from, end: to,
                                                       matching: args.query, limit: budget, chat: chat, chatType: type) {
            add(.init(key: item.key, title: item.title, date: item.messageDate, mine: item.mine,
                      body: item.extractedText, chat: item.chatTitle, sender: item.sender))
        }
        let values: [Object] = hits.sorted(by: newest).dropFirst(args.offset).prefix(args.limit + 1).map { row in
            let match = row.body.range(of: args.query, options: .caseInsensitive)
            let offset =
                match.flatMap { row.body.index($0.lowerBound, offsetBy: -48, limitedBy: row.body.startIndex) }
                ?? row.body.startIndex
            var value: Object = [
                "ref": DreamInputs.reference("wechat", row.key),
                "date": Self.iso(row.date), "title": Self.excerpt(row.title),
                "excerpt": Self.excerpt(String(row.body[offset...].prefix(280))),
            ]
            value["mine"] = row.mine
            return value
        }
        var result = args.page(values)
        result["source"] = "wechat"
        result["cached"] = true
        return result
    }
}
