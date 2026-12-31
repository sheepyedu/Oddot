import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation
import SQLite3

struct MediaCommittedResult: Sendable {
    let sourceRef, pack, mediaKind: String
    let messageDate: Date
    let chatTitle, sender: String
    let mine: Bool?
    let directKey: String?
    let scopeKey, extractedText: String
    let revision: Int64?

    var key: String { "media:\(sourceRef):\(pack)" }
    static func label(_ pack: String) -> String {
        switch pack {
        case "ocr": OddotLanguage.text("图片文字", "Image text")
        case "frames": OddotLanguage.text("视频画面", "Video frames")
        case "transcribe": OddotLanguage.text("语音转写", "Transcript")
        default: OddotLanguage.text("文档内容", "Document text")
        }
    }
    var title: String {
        let label = Self.label(pack)
        return chatTitle.isEmpty ? label : "\(chatTitle) · \(label)"
    }
}

/// This is the entire on-disk snapshot locator. Never encode the message, its
/// packed fields, a URL from the message, or the attachment itself.
struct WeChatMediaJob: Sendable {
    struct Locator: Encodable, Sendable {
        let kind = "wechat_snapshot"
        let base, shard, table, peer: String
        let server, local, time, local_type: Int64

        var sourceRef: String {
            table + ":" + (server != 0 ? "s\(server)" : shard + ":l\(local)")
        }
        var valid: Bool {
            base.hasPrefix("/") && !base.utf8.contains(0) && !base.split(separator: "/").contains("..")
                && shard.wholeMatch(of: #/message_[0-9]+\.db/#) != nil
                && !peer.isEmpty && peer.count <= 512 && !peer.utf8.contains(0)
                && table == WeChatSnapshot.table(peer)
        }
    }
    let sourceRef, pack, mediaKind: String
    let locator: Locator
    let chatTitle, sender: String
    let mine: Bool?
    let directKey: String?
}

enum MediaQueueStore: Sendable {
    private static let unavailable = MemoryTools.Issue.unavailable
    private static let filename = "media-queue-v1.sqlite3"

    private struct Config: Decodable {
        let version: Int
        let sources: [String: Bool]
        let limitedPacks: [String: [String]]?
    }

    static func canonical(_ id: String) -> String {
        if id.hasPrefix("feishu@"), let slot = ConnectorAccount("account-feishu-" + id.dropFirst(7)) {
            return slot.id
        }
        return id
    }

    private static func aliases(_ source: String) -> [String] {
        let id = canonical(source)
        if let slot = ConnectorAccount(id), slot.provider == "feishu" { return [id, "feishu@\(slot.number)"] }
        return [id]
    }

    private static func supports(_ id: String) -> Bool {
        ["feishu", "feishu-workspace", "wechat", "wechat-export"].contains(ConnectorAccount.provider(id))
    }

    // Read a single, fail-closed grant snapshot for the whole pass. A canonical
    // entry wins over a legacy alias, even if it explicitly denies access.
    private static func authorizations(root: URL) -> [String: Set<String>] {
        guard let dir = try? directory(root, create: false) else { return [:] }
        let fd = open(dir.appendingPathComponent("multimodal.json").path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return [:] }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= 65536,
              let data = try? handle.read(upToCount: 65537), data.count <= 65536,
              let config = try? JSONDecoder().decode(Config.self, from: data), config.version == 1
        else { return [:] }
        let timing = try? ConnectorTiming.load(root)
        let all = Set(MediaPack.allCases.map(\.rawValue))
        var grants = [String: Set<String>]()
        for (key, enabled) in config.sources {
            let id = canonical(key)
            guard supports(id), config.sources[id] ?? enabled else { continue }
            if isFeishu(id) {
                guard let timing, timing[id]?.enabled != false,
                      !FileManager.default.fileExists(atPath: root.appendingPathComponent(ConnectorAccount.folder(id) + "/paused").path)
                else { continue }
            }
            let approved = config.limitedPacks?[id].map { Set($0) } ?? all
            if !approved.isEmpty, approved.isSubset(of: all) { grants[id] = approved }
        }
        return grants
    }

    private static func isFeishu(_ source: String) -> Bool {
        ["feishu", "feishu-workspace"].contains(ConnectorAccount.provider(canonical(source)))
    }

    static func enabledSources(root: URL) -> Set<String> {
        Set(authorizations(root: root).keys)
    }

    static func isMultimodalEnabled(source: String, root: URL) -> Bool {
        let id = canonical(source)
        return supports(id) && enabledSources(root: root).contains(id)
    }

    static func grants(_ sources: Set<String>, root: URL) -> Set<String> {
        let supported = Set(sources.map(canonical).filter(supports))
        return supported.isEmpty ? [] : enabledSources(root: root).intersection(supported)
    }

    static func installedPacks(root: URL) -> Set<String> {
        guard let dir = try? directory(root, create: false) else { return [] }
        let folder = dir.appendingPathComponent("media-v1")
        guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return [] }
        return Set(MediaPack.allCases.compactMap { pack in
            guard let bytes = try? LocalConnector.read(folder.appendingPathComponent(pack.rawValue + ".json"), max: 4096),
                  ExchangePackage.digest(bytes) == pack.pin else { return nil }
            return pack.rawValue
        })
    }

    // Keep macOS's /var and /tmp aliases usable without following redirects in
    // the profile, the queue directory, the database or its SQLite sidecars.
    private static func directory(_ root: URL, create: Bool) throws -> URL? {
        guard root.isFileURL else { throw unavailable }
        var path = root.path
        if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { path = "/private" + path }
        let dir = path + "/oddot"
        if create {
            if !FileManager.default.fileExists(atPath: path) {
                let base = (path as NSString).deletingLastPathComponent
                let fd = open(base, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
                guard fd >= 0 else { throw unavailable }
                defer { close(fd) }
                guard mkdirat(fd, root.lastPathComponent, 0o700) == 0 || errno == EEXIST else { throw unavailable }
            }
            let parent = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard parent >= 0 else { throw unavailable }
            defer { close(parent) }
            guard mkdirat(parent, "oddot", 0o700) == 0 || errno == EEXIST else { throw unavailable }
        }
        let fd = open(dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        if fd < 0, errno == ENOENT, !create { return nil }
        guard fd >= 0 else { throw unavailable }
        defer { close(fd) }
        if create, fchmod(fd, 0o700) != 0 { throw unavailable }
        return URL(fileURLWithPath: dir, isDirectory: true)
    }

    private struct Database {
        let db: OpaquePointer
        func exec(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw unavailable }
        }
        func run(_ sql: String, _ values: [String?] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
            var ptr: OpaquePointer?
            defer { sqlite3_finalize(ptr) }
            guard sqlite3_prepare_v2(db, sql, -1, &ptr, nil) == SQLITE_OK, let stmt = ptr else { throw unavailable }
            for (i, value) in values.enumerated() {
                let index = Int32(i + 1)
                let code = value.map { sqlite3_bind_text(stmt, index, $0, Int32($0.utf8.count),
                                                         unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                    ?? sqlite3_bind_null(stmt, index)
                guard code == SQLITE_OK else { throw unavailable }
            }
            while true {
                try Task.checkCancellation()
                switch sqlite3_step(stmt) {
                case SQLITE_ROW: try row(stmt)
                case SQLITE_DONE: return
                default: throw unavailable
                }
            }
        }

        func prepareStaging() throws {
            try exec("""
                CREATE TABLE IF NOT EXISTS staged_results(
                    source TEXT NOT NULL, source_ref TEXT NOT NULL, pack TEXT NOT NULL, media_kind TEXT NOT NULL,
                    message_time_ms INTEGER NOT NULL, chat_title TEXT NOT NULL DEFAULT '', sender TEXT NOT NULL DEFAULT '',
                    mine INTEGER, direct_key TEXT, scope_key TEXT NOT NULL DEFAULT '', content_hash TEXT NOT NULL,
                    extracted_text TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY(source,source_ref,pack));
                """)
        }

        func prepare() throws {
            try exec("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS jobs(
                    job_id TEXT PRIMARY KEY, source TEXT NOT NULL, source_ref TEXT NOT NULL,
                    pack TEXT NOT NULL CHECK(pack IN ('ocr','frames','transcribe','document')),
                    media_kind TEXT NOT NULL, locator_json TEXT NOT NULL, message_time_ms INTEGER NOT NULL,
                    chat_title TEXT NOT NULL DEFAULT '', sender TEXT NOT NULL DEFAULT '', mine INTEGER,
                    direct_key TEXT, scope_key TEXT NOT NULL DEFAULT '',
                    status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','processing','done','failed','skipped','denied')),
                    attempts INTEGER NOT NULL DEFAULT 0, retry_at INTEGER NOT NULL DEFAULT 0, enqueued_at INTEGER NOT NULL,
                    started_at INTEGER, finished_at INTEGER, error TEXT);
                CREATE TABLE IF NOT EXISTS results(
                    source TEXT NOT NULL, source_ref TEXT NOT NULL, pack TEXT NOT NULL, media_kind TEXT NOT NULL,
                    message_time_ms INTEGER NOT NULL, chat_title TEXT NOT NULL DEFAULT '', sender TEXT NOT NULL DEFAULT '',
                    mine INTEGER, direct_key TEXT, scope_key TEXT NOT NULL DEFAULT '', content_hash TEXT NOT NULL,
                    extracted_text TEXT NOT NULL, created_at INTEGER NOT NULL,
                    committed_batch_id INTEGER, committed_at INTEGER, PRIMARY KEY(source,source_ref,pack));
                CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY,value TEXT NOT NULL);
                CREATE INDEX IF NOT EXISTS jobs_queue ON jobs(status,retry_at,enqueued_at);
                CREATE INDEX IF NOT EXISTS idx_jobs_pack_status ON jobs(pack,status,retry_at,enqueued_at);
                CREATE INDEX IF NOT EXISTS idx_jobs_source ON jobs(source,source_ref);
                CREATE INDEX IF NOT EXISTS idx_results_source_committed ON results(source,committed_batch_id,message_time_ms);
                CREATE INDEX IF NOT EXISTS results_window ON results(source,message_time_ms) WHERE committed_batch_id IS NOT NULL;
                CREATE INDEX IF NOT EXISTS results_staged ON results(created_at) WHERE committed_batch_id IS NULL;
                """)
            try prepareStaging()
        }
    }

    private enum Access { case read, coordinate, write }

    private static func database<T>(_ root: URL, access: Access = .read, missing: T,
                                    _ body: (Database) throws -> T) throws -> T {
        let write = access == .write
        guard let folder = try directory(root, create: write) else { return missing }
        let path = folder.appendingPathComponent(filename).path
        for suffix in ["", "-journal", "-wal", "-shm"] {
            var info = stat()
            if lstat(path + suffix, &info) == 0 {
                guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else { throw unavailable }
                if write, (info.st_mode & 0o777) != 0o600 {
                    guard fchmodat(AT_FDCWD, path + suffix, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else { throw unavailable }
                }
            } else if errno != ENOENT { throw unavailable }
            else if suffix.isEmpty {
                guard write else { return missing }
                // Avoid opening and closing an existing SQLite file outside
                // SQLite: doing so can release another connection's POSIX locks.
                let fd = open(path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
                if fd >= 0 { close(fd) } else if errno != EEXIST { throw unavailable }
            }
        }
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        // Python removes the last WAL/SHM files when it closes its connection.
        // Apple's read-only SQLite then reports SQLITE_CANTOPEN. The coordinator
        // may recreate the sidecars for an existing queue, but cannot modify
        // rows. Evidence, cache and watermark readers remain strictly read-only.
        let flags = SQLITE_OPEN_NOFOLLOW | (access == .read ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE)
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else { throw unavailable }
        let db = Database(db: handle)
        try db.exec("PRAGMA busy_timeout=5000; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY")
        if access != .read {
            var persist: Int32 = 1
            guard sqlite3_file_control(handle, "main", SQLITE_FCNTL_PERSIST_WAL, &persist) == SQLITE_OK
            else { throw unavailable }
        }
        if write { try db.prepare() }
        else {
            // Upgrade a pre-staging queue on the coordinator only. Read-only
            // evidence queries do not migrate or create databases.
            if access == .coordinate { try db.prepareStaging() }
            try db.exec("PRAGMA query_only=ON")
        }
        return try body(db)
    }

    private static func text(_ s: OpaquePointer, _ i: Int32) -> String {
        guard let bytes = sqlite3_column_text(s, i) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(s, i))), as: UTF8.self)
    }

    typealias Counts = (pending: Int, processing: Int, done: Int, failed: Int)
    static func queueCounts(root: URL) -> [String: Counts] {
        (try? database(root, missing: [String: Counts]()) { db in
            var counts = [String: Counts]()
            try db.run("""
                SELECT pack,sum(status='pending'),sum(status='processing'),sum(status='done'),sum(status='failed')
                FROM jobs GROUP BY pack
                """) { s in
                counts[text(s, 0)] = (Int(sqlite3_column_int64(s, 1)), Int(sqlite3_column_int64(s, 2)),
                                      Int(sqlite3_column_int64(s, 3)), Int(sqlite3_column_int64(s, 4)))
            }
            return counts
        }) ?? [:]
    }

    // Legacy snapshot keys are bare session IDs. Export keys retain their
    // namespace so a title cannot acquire an ID's allowlist permission.
    struct ChatKey {
        let identity: String
        let kind: WeChatConversation.Kind

        init?(_ raw: String, native: Bool) {
            var value = raw
            var explicit: WeChatConversation.Kind?
            for category in [WeChatConversation.Kind.direct, .group, .unknown] {
                let prefix = category.rawValue + ":"
                if value.hasPrefix(prefix) {
                    explicit = category
                    value.removeFirst(prefix.count)
                    guard value.hasPrefix("id:") || value.hasPrefix("name:") else { return nil }
                    break
                }
            }
            let named = value.hasPrefix("name:")
            if !named && !value.hasPrefix("id:") { value = "id:" + value }
            let peer = String(value.dropFirst(named ? 5 : 3))
            guard !peer.isEmpty, !peer.utf8.contains(0), !native || !named else { return nil }
            identity = value
            let inferred: WeChatConversation.Kind
            if !named && peer.hasSuffix("@chatroom") { inferred = .group }
            else if native || (!named && (peer.hasPrefix("wxid_") || peer == "filehelper")) { inferred = .direct }
            else { inferred = .unknown }
            if let explicit, (native || inferred == .group) && explicit != inferred { return nil }
            kind = explicit ?? inferred
        }
    }

    struct ChatSelection {
        let scope: WeChatImportScope
        let identities: Set<String>
        init(_ scope: WeChatImportScope) {
            self.scope = scope
            identities = Set(scope.peers.compactMap { ChatKey($0, native: false)?.identity })
        }
        func includes(_ key: ChatKey) -> Bool {
            switch key.kind {
            case .direct: guard scope.direct else { return false }
            case .group: guard scope.group else { return false }
            case .unknown: guard scope.direct && scope.group else { return false }
            }
            switch scope.mode {
            case .all: return true
            case .allow: return identities.contains(key.identity)
            case .deny: return !identities.contains(key.identity)
            }
        }
    }

    private struct Admission: Equatable {
        var scope: WeChatImportScope?
        var receipt: Date?
        var selection: String?
        var snapshot: UInt64?
        var packs = Set<String>()
    }

    private static func admission(root: URL, source: String) throws -> Admission? {
        guard let packs = authorizations(root: root)[source],
              try ConnectorTiming.load(root)[source]?.enabled != false,
              !FileManager.default.fileExists(atPath: root.appendingPathComponent(ConnectorAccount.folder(source) + "/paused").path)
        else { return nil }
        if source == "wechat" {
            guard WeChatSnapshot.permitted(root) else { return nil }
            return Admission(scope: try WeChatImportScope.load(root), packs: packs)
        }
        guard ConnectorAccount(source)?.readable(root) != false, let projection = MemoryTools.projection(source)
        else { return nil }
        var info = stat()
        guard lstat(root.appendingPathComponent(projection.file + ".sqlite3").path, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG else { return nil }
        var grant = Admission(snapshot: UInt64(info.st_ino), packs: packs)
        if source == "wechat-export" || source == "feishu-workspace" {
            guard let feed = ExtraSource.info(source), feed.installed(root),
                  let receipt = feed.receipt(root), receipt.count > 0,
                  !FileManager.default.fileExists(atPath: feed.file(root, "failure").path) else { return nil }
            grant.receipt = receipt.date
            grant.selection = receipt.scope
            if source == "wechat-export" { grant.scope = receipt.wechatScope ?? WeChatImportScope() }
        }
        return grant
    }

    /// Read in small batches and validate the actual parent before counting a
    /// hit. Stale rows must not hide later valid hits on a paginated search.
    static func committedResults(root: URL, source requested: String, start: Date, end: Date,
                                 wechatScope: WeChatImportScope? = nil, referencesOnly: Bool = false,
                                 matching query: String = "", limit: Int? = nil, chat: String = "",
                                 chatType: String? = nil) throws -> [MediaCommittedResult] {
        let source = canonical(requested)
        guard start < end, (limit ?? 1) > 0, supports(source),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("oddot/" + filename).path),
              let grant = try admission(root: root, source: source) else { return [] }
        let selections = [grant.scope, wechatScope].compactMap { $0.map(ChatSelection.init) }
        let native = source == "wechat"
        let filter: ([MediaCommittedResult]) throws -> [MediaCommittedResult]
        if native {
            filter = try WeChatSnapshot.mediaParents(root: root)
        } else {
            filter = { try MemoryTools.visibleMediaParents($0, source: source, root: root) }
        }
        let results: [MediaCommittedResult] = try database(root, missing: []) { db in
            var items = [MediaCommittedResult](), pending = [MediaCommittedResult]()
            let ids = aliases(source)
            var bindings: [String?] = [ids.first, ids.last, String(Int64(floor(start.timeIntervalSince1970 * 1000))),
                                      String(Int64(ceil(end.timeIntervalSince1970 * 1000)))]
            var fields = "source_ref,pack,message_time_ms,scope_key"
            var whereSQL = ids.count == 1 ? "source=?1" : "source IN (?1,?2)"
            whereSQL += " AND committed_batch_id IS NOT NULL AND message_time_ms>=?3 AND message_time_ms<?4"
            if !referencesOnly {
                fields += ",media_kind,chat_title,sender,mine,direct_key"
                if limit != nil {
                    // Literal search, matching the connector SQL (including % and _).
                    fields += ",substr(extracted_text,max(1,instr(lower(extracted_text),lower(?5))-48),280)"
                    whereSQL += """
                         AND (?5='' OR instr(lower(chat_title),lower(?5))>0 OR instr(lower(extracted_text),lower(?5))>0
                              OR instr(lower(CASE pack WHEN 'ocr' THEN ?6 WHEN 'frames' THEN ?7
                                               WHEN 'transcribe' THEN ?8 ELSE ?9 END),lower(?5))>0)
                         AND (?10='' OR instr(lower(chat_title),lower(?10))>0)
                        """
                    bindings += [query] + ["ocr","frames","transcribe","document"].map(MediaCommittedResult.label) + [chat]
                } else { fields += ",extracted_text" }
            }
            let im = ConnectorAccount.provider(source) == "feishu"
            if im {
                // Old databases did not encode a revision. New IM results must
                // match the live parent even during an interrupted sync.
                fields += """
                    ,(SELECT CASE WHEN json_valid(j.locator_json)
                       THEN json_extract(j.locator_json,'$.revision') END FROM jobs j
                       WHERE j.source=results.source AND j.source_ref=results.source_ref
                         AND j.pack=results.pack LIMIT 1)
                    """
            }
            if source == "feishu-workspace" {
                whereSQL += """
                     AND NOT EXISTS(SELECT 1 FROM jobs j WHERE j.source=results.source
                        AND j.source_ref=results.source_ref AND j.pack=results.pack AND j.status<>'done')
                    """
            }
            func flush() throws {
                guard !pending.isEmpty else { return }
                let valid = try filter(pending)
                items += valid.prefix((limit ?? Int.max) - items.count)
                pending.removeAll(keepingCapacity: true)
            }
            // An indexed time-order scan stops as soon as the authorized
            // result budget is filled. Only a bounded excerpt crosses to Swift.
            struct Full: Error {}
            var window = min(128, limit ?? 128)
            let order = limit == nil ? "message_time_ms,source_ref,pack" : "message_time_ms DESC,source_ref||':'||pack"
            do {
                try db.run("SELECT \(fields) FROM results WHERE \(whereSQL) ORDER BY \(order)", bindings) { s in
                    let date = Date(timeIntervalSince1970: sqlite3_column_double(s, 2) / 1000)
                    guard start <= date, date < end, grant.packs.contains(text(s, 1)) else { return }
                    let revisionIndex: Int32 = referencesOnly ? 4 : 10
                    let revision = im && sqlite3_column_type(s, revisionIndex) == SQLITE_INTEGER
                        ? sqlite3_column_int64(s, revisionIndex) : nil
                    let scope = text(s, 3)
                    if !selections.isEmpty {
                        guard let key = ChatKey(scope, native: native), selections.allSatisfy({ $0.includes(key) }),
                              chatType == nil || key.kind.rawValue == chatType else { return }
                    }
                    let direct = referencesOnly ? "" : text(s, 8)
                    let mine: Bool? = referencesOnly || sqlite3_column_type(s, 7) == SQLITE_NULL ? nil : sqlite3_column_int(s, 7) == 1
                    pending.append(MediaCommittedResult(
                        sourceRef: text(s, 0), pack: text(s, 1), mediaKind: referencesOnly ? "" : text(s, 4), messageDate: date,
                        chatTitle: referencesOnly ? "" : text(s, 5), sender: referencesOnly ? "" : text(s, 6), mine: mine,
                        directKey: direct.isEmpty ? nil : direct, scopeKey: scope,
                        extractedText: referencesOnly ? "" : text(s, 9), revision: revision))
                    if pending.count >= window {
                        try flush()
                        if items.count == limit { throw Full() }
                        // Avoid one parent query per stale hit on a sparse page.
                        window = 128
                    }
                }
                try flush()
            } catch is Full {}
            return items
        }
        guard !results.isEmpty, try admission(root: root, source: source) == grant else { return [] }
        return results
    }

    static func cachedText(root: URL, source: String, sourceRef: String) -> String? {
        cachedText(root: root, source: source, refs: [sourceRef])[sourceRef]
    }

    // One indexed lookup per projection batch instead of reopening SQLite for
    // every photo in a long conversation. Staged text never enters a search.
    static func cachedText(root: URL, source: String, refs: [String], scope: WeChatImportScope? = nil) -> [String: String] {
        // Feishu evidence needs the live parent and revision joins above.
        guard !isFeishu(source), isMultimodalEnabled(source: source, root: root) else { return [:] }
        let ids = aliases(source)
        let selection: ChatSelection?
        if source == "wechat" {
            guard let current = scope ?? (try? WeChatImportScope.load(root)) else { return [:] }
            selection = ChatSelection(current)
        } else { selection = scope.map(ChatSelection.init) }
        return (try? database(root, missing: [String: String]()) { db in
            let keys = String(decoding: try JSONEncoder().encode(refs), as: UTF8.self)
            var values = [String: String]()
            try db.run("""
                SELECT source_ref,extracted_text,scope_key FROM results WHERE source IN (?,?) AND committed_batch_id IS NOT NULL
                AND source_ref IN (SELECT value FROM json_each(?)) ORDER BY source_ref,pack
                """, [ids.first, ids.last, keys]) { s in
                if let selection {
                    guard let key = ChatKey(text(s, 2), native: source == "wechat"), selection.includes(key) else { return }
                }
                let key = text(s, 0)
                if values[key] != nil { values[key]?.append("\n") }
                values[key, default: ""] += text(s, 1)
            }
            return values
        }) ?? [:]
    }

    static func enqueueWeChatMedia(root: URL, jobs: [WeChatMediaJob]) throws {
        guard !jobs.isEmpty, isMultimodalEnabled(source: "wechat", root: root) else { return }
        let packs = installedPacks(root: root)
        guard jobs.contains(where: { packs.contains($0.pack) }) else { return }
        let inserted = try database(root, access: .write, missing: false) { db in
            try db.exec("BEGIN IMMEDIATE")
            guard isMultimodalEnabled(source: "wechat", root: root) else { return false }
            let selection = ChatSelection(try WeChatImportScope.load(root))
            let enqueued = String(Int64(Date().timeIntervalSince1970 * 1000))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            for job in jobs where packs.contains(job.pack) {
                let pointer = job.locator
                guard pointer.valid, pointer.sourceRef == job.sourceRef,
                      let key = ChatKey(pointer.peer, native: true), selection.includes(key),
                      let ms = Int64(exactly: Double(pointer.time) * 1000) else { continue }
                let scope = key.kind.rawValue + ":" + key.identity
                let bytes = try encoder.encode(pointer)
                guard bytes.count <= 16384 else { continue }
                let locator = String(decoding: bytes, as: UTF8.self)
                let hash = DreamInputs.hex(SHA256.hash(data: bytes))
                let identity = "wechat\0\(job.sourceRef)\0\(job.pack)\0\(hash)"
                let id = DreamInputs.hex(SHA256.hash(data: Data(identity.utf8)).prefix(16))
                var current = false
                try db.run("SELECT status,error FROM jobs WHERE job_id=? AND scope_key=?", [id, scope]) { s in
                    current = text(s, 0) != "skipped" || sqlite3_column_type(s, 1) != SQLITE_NULL
                }
                if current { continue }
                // Replacing a locator invalidates the old claim (including a
                // running decoder) and its draft, never the last published text.
                let match = " WHERE source='wechat' AND source_ref=? AND pack=?"
                let values = [job.sourceRef, job.pack]
                try db.run("DELETE FROM jobs" + match, values)
                try db.run("DELETE FROM staged_results" + match, values)
                try db.run("DELETE FROM results" + match + " AND committed_batch_id IS NULL", values)
                try db.run("""
                    INSERT INTO jobs(job_id,source,source_ref,pack,media_kind,locator_json,message_time_ms,
                        chat_title,sender,mine,direct_key,scope_key,status,attempts,enqueued_at)
                    VALUES(?,'wechat',?,?,?,?,?,?,?,?,?,?,'pending',0,?)
                    """, [id, job.sourceRef, job.pack, job.mediaKind, locator, String(ms),
                          String(job.chatTitle.prefix(500)), String(job.sender.prefix(200)),
                          job.mine.map { $0 ? "1" : "0" }, job.directKey, scope, enqueued])
            }
            try db.exec("COMMIT")
            return sqlite3_total_changes(db.db) > 0
        }
        if inserted { NotificationCenter.default.post(name: .init("oddot.mediaQueue.kick"), object: nil) }
    }

    static func committedWatermark(root: URL, source: String) -> String? {
        try? database(root, missing: nil as String?) { db in
            let ids = aliases(source)
            var result: String?
            try db.run("SELECT value FROM meta WHERE key=?", ["source_gen:" + canonical(source)]) { result = text($0, 0) }
            if let result { return result }
            try db.run("SELECT max(committed_batch_id),count(*) FROM results WHERE source IN (?,?) AND committed_batch_id IS NOT NULL",
                       [ids.first, ids.last]) { s in
                if sqlite3_column_int64(s, 1) > 0 { result = "b\(sqlite3_column_int64(s, 0)):c\(sqlite3_column_int64(s, 1))" }
            }
            return result
        }
    }

    private static func advance(_ source: String, in db: Database) throws {
        try db.run("""
            INSERT INTO meta(key,value) VALUES(?,'1')
            ON CONFLICT(key) DO UPDATE SET value=CAST(meta.value AS INTEGER)+1
            """, ["source_gen:" + canonical(source)])
    }

    static func clearSource(root: URL, source: String) throws {
        try revoke(root: root, source: source, disconnect: true) { commit in try commit() }
    }

    // Disconnect erases the source. An opt-out only retires unpublished
    // claims. Such jobs may be picked up again on explicit re-enablement.
    fileprivate static func revoke(root: URL, source: String, disconnect: Bool, obsolete: Candidate? = nil,
                                   publish: (() throws -> Void) throws -> Void) throws {
        try database(root, access: .write, missing: ()) { db in
            try db.exec("BEGIN IMMEDIATE")
            let ids = aliases(source)
            let values = [ids.first, ids.last]
            let match = " WHERE source IN (?,?)"
            if let obsolete {
                // A reconnect may race a decoder's exit. Only retire the exact
                // job that was in flight, never the replacement import.
                let claim = "SELECT source,source_ref,pack FROM jobs WHERE job_id=? AND enqueued_at=?"
                let key = [obsolete.id, obsolete.enqueued]
                let owned = " WHERE (source,source_ref,pack) IN (\(claim))"
                try db.run("DELETE FROM staged_results" + owned, key)
                try db.run("DELETE FROM results" + owned + " AND committed_batch_id IS NULL", key)
                try db.run("""
                    UPDATE jobs SET status='skipped',started_at=NULL,finished_at=NULL,error=NULL,retry_at=0
                    WHERE job_id=? AND enqueued_at=?
                    """, key)
            } else if disconnect {
                try db.run("DELETE FROM jobs" + match, values)
                try db.run("DELETE FROM results" + match, values)
                try advance(source, in: db)
            } else {
                try db.run("""
                    UPDATE jobs SET status='skipped',started_at=NULL,finished_at=NULL,error=NULL,retry_at=0
                    WHERE source IN (?,?) AND (status IN ('pending','processing') OR
                        (source,source_ref,pack) IN (SELECT source,source_ref,pack FROM staged_results
                           UNION ALL SELECT source,source_ref,pack FROM results WHERE committed_batch_id IS NULL))
                    """, values)
                try db.run("DELETE FROM results" + match + " AND committed_batch_id IS NULL", values)
            }
            if obsolete == nil { try db.run("DELETE FROM staged_results" + match, values) }
            try Task.checkCancellation()
            try publish { try db.exec("COMMIT") }
        }
    }

    struct State: Sendable {
        var pending = 0, processing = 0, staged = 0
        var nextRetry = 0.0, lastResult = 0.0, lastBatch = 0.0, started = 0.0
        var oldestDraft: TimeInterval?

        func delay(at now: Date) -> TimeInterval? {
            guard staged > 0 else { return nil }
            if pending == 0 && processing == 0 { return 0 }
            // A continuous trickle must not keep the first result hidden.
            // The writer checks Dreaming readiness again before committing.
            let byAge = min(oldestDraft ?? lastResult, lastResult) + 90
            let deadline = staged >= 50 ? min(byAge, lastBatch + 30) : byAge
            return max(0, deadline - now.timeIntervalSince1970)
        }
    }

    static func state(root: URL) throws -> State {
        try database(root, access: .coordinate, missing: State(), state)
    }

    fileprivate struct Candidate: Sendable {
        let source, id, enqueued: String
    }

    // Pin the CLI to a source so disconnecting A never kills B's decoder.
    // W1 reclaims stale leases and reopens eligible skipped jobs on drain.
    fileprivate static func nextJob(root: URL, now: Date, retry: inout TimeInterval?) throws -> Candidate? {
        try database(root, access: .coordinate, missing: nil as Candidate?) { db in
            var target: Candidate?
            let grants = authorizations(root: root)
            func pairs(_ installed: Set<String>? = nil) throws -> String {
                let approved = grants.flatMap { id, granted in
                    let packs = installed.map { granted.intersection($0) } ?? granted
                    return aliases(id).flatMap { source in packs.map { source + ":" + $0 } }
                }
                return String(decoding: try JSONEncoder().encode(approved), as: UTF8.self)
            }
            var ready = """
                status='processing' OR (status='pending' AND retry_at<=?
                AND source||':'||pack IN (SELECT value FROM json_each(?)))
                """
            var bindings = [String(Int64(now.timeIntervalSince1970)), try pairs()]
            try db.run("SELECT 1 FROM jobs WHERE status='skipped' AND error IS NULL LIMIT 1") { _ in
                let packs = installedPacks(root: root)
                guard !packs.isEmpty else { return }
                // Match the backend's recovery before ORDER BY, including a
                // previously skipped job that predates the first pending job.
                ready += """
                     OR (status='skipped' AND error IS NULL AND source||':'||pack IN (SELECT value FROM json_each(?)))
                    """
                bindings.append(try pairs(packs))
            }
            try db.run("""
                SELECT source,job_id,enqueued_at FROM jobs WHERE \(ready)
                ORDER BY enqueued_at,rowid LIMIT 1
                """, bindings) {
                target = Candidate(source: text($0, 0), id: text($0, 1), enqueued: text($0, 2))
            }
            if target == nil {
                // An immediate but disabled job must not suppress another
                // source's future retry, or cause a wake every second.
                try db.run("""
                    SELECT min(retry_at) FROM jobs WHERE status='pending'
                    AND source||':'||pack IN (SELECT value FROM json_each(?))
                    """, [bindings[1]]) { s in
                    if sqlite3_column_type(s, 0) != SQLITE_NULL {
                        retry = max(1, sqlite3_column_double(s, 0) - now.timeIntervalSince1970)
                    }
                }
            }
            return target
        }
    }

    private static func state(_ db: Database) throws -> State {
        var value = State()
        try db.run("""
            SELECT (SELECT count(*) FROM jobs WHERE status='pending'),
                   (SELECT count(*) FROM jobs WHERE status='processing'),
                   (SELECT min(coalesce(retry_at,0)) FROM jobs WHERE status='pending'),
                   count(*), max(created_at),
                   (SELECT value FROM meta WHERE key='last_result_at'),
                   (SELECT value FROM meta WHERE key='last_batch_at'),
                   (SELECT max(started_at) FROM jobs WHERE status='processing'), min(created_at)
            FROM (SELECT created_at FROM staged_results
                  UNION ALL SELECT created_at FROM results r WHERE committed_batch_id IS NULL
                    AND NOT EXISTS (SELECT 1 FROM staged_results s WHERE s.source=r.source
                                    AND s.source_ref=r.source_ref AND s.pack=r.pack))
            """) { s in
            value.pending = Int(sqlite3_column_int64(s, 0))
            value.processing = Int(sqlite3_column_int64(s, 1))
            value.nextRetry = sqlite3_column_double(s, 2)
            value.staged = Int(sqlite3_column_int64(s, 3))
            // The Python worker stores retry_at in seconds and event/receipt times in milliseconds.
            value.lastResult = max(sqlite3_column_double(s, 4), sqlite3_column_double(s, 5)) / 1000
            value.lastBatch = sqlite3_column_double(s, 6) / 1000
            value.started = sqlite3_column_double(s, 7) / 1000
            if value.staged > 0 { value.oldestDraft = sqlite3_column_double(s, 8) / 1000 }
        }
        return value
    }

    static func commitStagedBatch(root: URL, now: Date = Date()) throws -> (batchID: Int, count: Int) {
        try commitStagedBatch(root: root, now: now, gate: nil)
    }

    // The runtime checks readiness again under the writer lock. Only the
    // final WAL publication needs to be serialized with DreamRuntime on main.
    fileprivate static func commitStagedBatch(root: URL, now: Date,
        gate: ((() throws -> Void) throws -> Bool)?) throws -> (batchID: Int, count: Int) {
        try database(root, access: .write, missing: (0, 0)) { db in
            try db.exec("BEGIN IMMEDIATE")
            var batch = 0
            try db.run("SELECT value FROM meta WHERE key='last_batch_id'") { s in
                batch = Int(sqlite3_column_int64(s, 0))
            }
            // A permission change can occur after the worker staged its output,
            // including while the app was closed. Retire only those drafts.
            let permissions = authorizations(root: root)
            var retiring = [(String, String)]()
            try db.run("""
                SELECT source,pack FROM staged_results
                UNION SELECT source,pack FROM results WHERE committed_batch_id IS NULL
                """) { stmt in
                let id = text(stmt, 0), pack = text(stmt, 1)
                if isFeishu(id), permissions[canonical(id)]?.contains(pack) != true {
                    retiring.append((id, pack))
                }
            }
            for (source, pack) in retiring {
                let key = [source, pack]
                // Preserve ownerless legacy drafts during a manual migration.
                let live = gate != nil || (try? ConnectorTiming.load(root))?[canonical(source)]?.enabled == false
                let owned = live ? "" : " AND source_ref IN (SELECT source_ref FROM jobs WHERE source=? AND pack=?)"
                try db.run("""
                    UPDATE jobs SET status='skipped',error=NULL,started_at=NULL,finished_at=NULL,retry_at=0
                    WHERE source=? AND pack=? AND source_ref IN (
                        SELECT source_ref FROM staged_results WHERE source=? AND pack=?
                        UNION SELECT source_ref FROM results WHERE source=? AND pack=? AND committed_batch_id IS NULL)
                    """, key + key + key)
                let bindings = live ? key : key + key
                try db.run("DELETE FROM staged_results WHERE source=? AND pack=?" + owned, bindings)
                try db.run("DELETE FROM results WHERE source=? AND pack=? AND committed_batch_id IS NULL" + owned, bindings)
            }
            let current = try state(db)
            guard current.staged > 0, gate == nil || current.delay(at: now) == 0 else {
                if !retiring.isEmpty { try db.exec("COMMIT") }
                return (batch, 0)
            }
            guard batch >= 0, batch < Int.max else { throw unavailable }
            let id = String(batch + 1), time = String(Int64(now.timeIntervalSince1970 * 1000))
            var sources = Set<String>()
            try db.run("SELECT source FROM staged_results UNION SELECT source FROM results WHERE committed_batch_id IS NULL") {
                sources.insert(canonical(text($0, 0)))
            }
            try db.run("UPDATE results SET committed_batch_id=?,committed_at=? WHERE committed_batch_id IS NULL",
                       [id, time])
            // The newer staged copy wins if a legacy draft shares its key.
            let fields = """
                source,source_ref,pack,media_kind,message_time_ms,chat_title,sender,mine,
                direct_key,scope_key,content_hash,extracted_text,created_at
                """
            try db.run("""
                INSERT OR REPLACE INTO results(\(fields),committed_batch_id,committed_at)
                SELECT \(fields),?,? FROM staged_results
                """, [id, time])
            try db.exec("DELETE FROM staged_results")
            for source in sources { try advance(source, in: db) }
            try db.run("INSERT OR REPLACE INTO meta(key,value) VALUES('last_batch_id',?),('last_batch_at',?)",
                       [id, time])
            try Task.checkCancellation()
            if let gate {
                guard try gate({ try db.exec("COMMIT") }) else { return (batch, 0) }
            } else {
                try db.exec("COMMIT")
            }
            return (batch + 1, current.staged)
        }
    }
}

@MainActor final class MediaQueueRuntime: ObservableObject {
    static let shared = MediaQueueRuntime()
    typealias Runner = @Sendable (URL) async throws -> Void
    typealias Busy = @MainActor @Sendable () -> Bool
    private let clock: @Sendable () -> Date
    private let runner: Runner?
    private let busy: Busy
    private var observers = Set<AnyCancellable>()
    private var root: URL?
    private var drain: Task<Void, Never>?
    private var wake: Task<Void, Never>?
    private var again = false
    private var removals = [String: Task<Void, Never>]()
    // Sleeping wake timers and durable pending rows do not hold up installation.
    var hasInFlightWork: Bool { drain != nil || !removals.isEmpty }
    // Let the active decoder finish before updating. The next job remains in
    // SQLite. An abandoned handoff releases the in-memory hold on its own.
    private var updateHold: Task<Void, Never>?
    func yieldBetweenJobsForUpdate() {
        guard root != nil, drain != nil else { return }
        updateHold?.cancel()
        updateHold = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.releaseUpdateHold()
        }
    }
    func releaseUpdateHold() {
        guard let hold = updateHold else { return }
        updateHold = nil
        hold.cancel()
        if drain == nil { kick() }
    }
    private var runGeneration = [String: UInt64]()
    private var drainingJob: MediaQueueStore.Candidate?
    private var retired = [String: MediaQueueStore.Candidate]()
    private var grants = Set<String>()
    private var backoff = 1.0

    init(clock: @escaping @Sendable () -> Date = { Date() },
         busy: @escaping Busy = { DreamRuntime.shared.busy },
         runner: Runner? = nil) {
        self.clock = clock
        self.busy = busy
        self.runner = runner
    }

    deinit {
        drain?.cancel()
        wake?.cancel()
        for task in removals.values { task.cancel() }
    }

    func start(root: URL) {
        if self.root == root { kick(); return }
        stop()
        self.root = root
        grants = MediaQueueStore.enabledSources(root: root)
        let clear = Notification.Name("oddot.mediaQueue.clearSource")
        let changed = Notification.Name("oddot.multimodal.changed")
        let usage = Notification.Name("oddot.mediaQueue.usageChanged")
        for name in [Notification.Name("oddot.mediaQueue.kick"), changed, usage, clear, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] note in
                let source = (note.userInfo?["source"] as? String).map(MediaQueueStore.canonical)
                let enabled = note.userInfo?["enabled"] as? Bool
                let handle: @MainActor @Sendable () -> Void = { [weak self] in
                    guard let self, self.root == root else { return }
                    if let source, !source.isEmpty, name == clear || name == changed || name == usage {
                        let active = name != clear && enabled != false
                            && MediaQueueStore.isMultimodalEnabled(source: source, root: root)
                        self.transition(source, root: root, active: active, disconnect: name == clear)
                    } else if name != clear {
                        if name == changed || name == NSApplication.didBecomeActiveNotification {
                            let current = MediaQueueStore.enabledSources(root: root)
                            for id in current.symmetricDifference(self.grants) {
                                self.transition(id, root: root, active: current.contains(id), disconnect: false)
                            }
                        }
                        self.kick()
                    }
                }
                // Preserve the order of back-to-back disconnect/re-enable events.
                if Thread.isMainThread { MainActor.assumeIsolated { handle() } }
                else { DispatchQueue.main.async(execute: handle) }
            }.store(in: &observers)
        }
        kick()
    }

    func stop() {
        observers.removeAll()
        root = nil
        releaseUpdateHold()
        wake?.cancel()
        wake = nil
        // Keep the slot occupied until its child has actually exited.
        drain?.cancel()
        drainingJob = nil
        retired.removeAll()
        grants.removeAll()
        for source in runGeneration.keys { runGeneration[source, default: 0] += 1 }
        for task in removals.values { task.cancel() }
        removals.removeAll()
        again = false
        backoff = 1
    }

    private static func updated() {
        NotificationCenter.default.post(name: .init("oddot.mediaQueue.updated"), object: nil)
    }

    // A reconnect supersedes *all* retries for the earlier disconnect. The
    // token is checked at COMMIT too, in case SQLite waited for a writer.
    private func transition(_ source: String, root: URL, active: Bool, disconnect: Bool) {
        if active { grants.insert(source) } else { grants.remove(source) }
        runGeneration[source, default: 0] += 1
        let generation = runGeneration[source]!
        removals.removeValue(forKey: source)?.cancel()
        if !active, let job = drainingJob, MediaQueueStore.canonical(job.source) == source {
            retired[source] = job
            drain?.cancel()
        }
        let obsolete = active ? retired[source] : nil
        guard !active || obsolete != nil else { kick(); return }
        let prior = retired[source] == nil ? nil : drain
        let wasDisabled = !MediaQueueStore.isMultimodalEnabled(source: source, root: root)
        let current: Busy = { [weak self] in self?.root == root && self?.runGeneration[source] == generation }
        removals[source] = Task.detached(priority: .utility) { [weak self] in
            // A runner that ignores cancellation may still write a draft.
            // Retire it before the next drain is allowed to publish anything.
            await prior?.value
            var delay = 1
            while !Task.isCancelled, await current() {
                do {
                    try MediaQueueStore.revoke(root: root, source: source, disconnect: disconnect, obsolete: obsolete) { commit in
                        try DispatchQueue.main.sync {
                            try MainActor.assumeIsolated {
                                guard current(), !Task.isCancelled,
                                      active || !wasDisabled || !MediaQueueStore.isMultimodalEnabled(source: source, root: root)
                                else { return }
                                try commit()
                            }
                        }
                    }
                    break
                } catch {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    delay = min(delay * 2, 60)
                }
            }
            await self?.didClear(source, root: root, generation: generation)
        }
    }

    private func didClear(_ source: String, root: URL, generation: UInt64) {
        guard self.root == root, runGeneration[source] == generation, !Task.isCancelled else { return }
        removals[source] = nil
        retired[source] = nil
        Self.updated()
        kick()
    }

    func kick() {
        guard let root, updateHold == nil else { return }
        wake?.cancel()
        wake = nil
        guard drain == nil, removals.isEmpty else { again = true; return }
        again = false
        let generation = runGeneration
        let blocked: Busy = { [weak self, busy] in
            guard let self, self.root == root, self.runGeneration == generation, self.removals.isEmpty else { return true }
            return busy()
        }
        drain = Task.detached(priority: .utility) { [weak self, clock, runner] in
            do {
                let delay = try await Self.step(root: root, clock: clock, runner: runner, busy: blocked) { [weak self] job in
                    guard let self, self.root == root, self.runGeneration == generation, self.removals.isEmpty
                    else { throw CancellationError() }
                    self.drainingJob = job
                }
                await self?.finished(delay: delay)
            } catch {
                await self?.finished(delay: nil, failed: !Task.isCancelled)
            }
        }
    }

    private func finished(delay: TimeInterval?, failed: Bool = false) {
        drain = nil
        drainingJob = nil
        guard root != nil else { return }
        if again { kick(); return }
        let interval = failed ? backoff : delay
        backoff = failed ? min(backoff * 2, 60) : 1
        guard let interval else { return }
        if interval <= 0 { kick(); return }
        wake = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(min(interval, 90))) } catch { return }
            self?.kick()
        }
    }

    private nonisolated static func publish(root: URL, now: Date, busy: @escaping Busy) async throws -> Bool {
        guard await !busy() else { return false }
        let result = try MediaQueueStore.commitStagedBatch(root: root, now: now) { commit in
            try DispatchQueue.main.sync {
                try MainActor.assumeIsolated {
                    guard !busy(), !Task.isCancelled else { return false }
                    try commit()
                    return true
                }
            }
        }
        if result.count > 0 { await updated() }
        return result.count > 0
    }

    private nonisolated static func step(root: URL, clock: @escaping @Sendable () -> Date,
                                         runner: Runner?, busy: @escaping Busy,
                                         begin: @MainActor @Sendable (MediaQueueStore.Candidate) throws -> Void) async throws -> TimeInterval? {
        try Task.checkCancellation()
        let state = try MediaQueueStore.state(root: root)
        let now = clock()
        var delay = state.delay(at: now)
        if delay == 0 {
            delay = try await publish(root: root, now: now, busy: busy) ? nil : 5
        }
        // Only the backend may reclaim a processing lease after a crash.
        if state.processing > 0 && now.timeIntervalSince1970 - state.started <= 300 { return min(delay ?? 10, 10) }
        var retry: TimeInterval?
        guard let job = try MediaQueueStore.nextJob(root: root, now: now, retry: &retry) else {
            guard let retry else { return delay }
            return min(delay ?? retry, retry)
        }
        try await begin(job)

        // A slow decoder must not postpone a quiet-window commit indefinitely.
        let timer = delay.map { seconds in
            Task {
                try await Task.sleep(for: .seconds(min(seconds, 90)))
                while !Task.isCancelled {
                    if try await publish(root: root, now: clock(), busy: busy) { return }
                    // The long-running decoder must not mask Dreaming becoming idle.
                    try await Task.sleep(for: .seconds(5))
                }
            }
        }
        defer { timer?.cancel() }
        try Task.checkCancellation()
        if let runner { try await runner(root) }
        else { try await runPython(root, source: job.source) }
        try Task.checkCancellation()
        // Reopen WAL sidecars before observers make their read-only badge queries.
        let next = try MediaQueueStore.state(root: root)
        await updated()
        if next.pending >= state.pending && next.staged == state.staged && next.nextRetry <= now.timeIntervalSince1970 {
            // A competing worker, a disabled source or a transient failure can
            // leave the same pending job visible even after a successful exit.
            throw MemoryTools.Issue.unavailable
        }
        return 0
    }

    private nonisolated static func runPython(_ root: URL, source: String) async throws {
        let resources = ConnectorRuntime.resources
        let process = Process()
        process.executableURL = resources.appendingPathComponent("python/bin/python3.12")
        process.currentDirectoryURL = resources.appendingPathComponent("modules")
        process.arguments = ["-B", "-m", "oddot_connectors.media_queue", "drain",
                             "--data-home", root.path, "--limit", "1", "--source", source]
        var env = OddotEdition.connectorEnvironment
        env["ODDOT_DATA_HOME"] = root.path
        env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        env["TMPDIR"] = NSTemporaryDirectory()
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        env["LC_ALL"] = "en_US.UTF-8"
        env["PYTHONNOUSERSITE"] = "1"
        env["PYTHONPATH"] = resources.appendingPathComponent("dependencies").path
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let deadline = ContinuousClock.now + .seconds(180)
        do {
            while process.isRunning {
                guard ContinuousClock.now < deadline else { throw MemoryTools.Issue.timeout }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            if process.isRunning { process.terminate() }
            let grace = ContinuousClock.now + .seconds(1)
            while process.isRunning && ContinuousClock.now < grace { usleep(10_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            throw error
        }
        guard process.terminationStatus == 0 else { throw MemoryTools.Issue.unavailable }
    }
}
