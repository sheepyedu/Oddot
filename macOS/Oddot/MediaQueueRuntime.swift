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

    var key: String { "media:\(sourceRef):\(pack)" }
    var title: String {
        let label: String
        switch pack {
        case "ocr": label = OddotLanguage.text("图片文字", "Image text")
        case "frames": label = OddotLanguage.text("视频画面", "Video frames")
        case "transcribe": label = OddotLanguage.text("语音转写", "Transcript")
        default: label = OddotLanguage.text("文档内容", "Document text")
        }
        return chatTitle.isEmpty ? label : "\(chatTitle) · \(label)"
    }
}

/// This is the entire on-disk snapshot locator. Never encode the message, its
/// packed fields, a URL from the message, or the attachment itself.
struct WeChatMediaJob: Sendable {
    struct Locator: Encodable, Sendable {
        let kind = "wechat_snapshot"
        let base, shard, table, peer: String
        let server, local, time: Int64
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
    }

    static func isMultimodalEnabled(source: String, root: URL) -> Bool {
        let provider = source.wholeMatch(of: #/feishu@[1-9][0-9]{0,8}/#) != nil ? "feishu" : ConnectorAccount.provider(source)
        guard ["feishu", "feishu-workspace", "wechat", "wechat-export"].contains(provider),
              let dir = try? directory(root, create: false) else { return false }
        let fd = open(dir.appendingPathComponent("multimodal.json").path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= 65536,
              let data = try? handle.read(upToCount: 65537), data.count <= 65536,
              let config = try? JSONDecoder().decode(Config.self, from: data), config.version == 1
        else { return false }
        return config.sources[source] ?? config.sources[provider] ?? false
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
        if write { try db.prepare() } else { try db.exec("PRAGMA query_only=ON") }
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

    static func scope(source: String, root: URL) throws -> WeChatImportScope? {
        switch source {
        case "wechat": return try WeChatImportScope.load(root)
        case "wechat-export":
            guard let feed = ExtraSource.info(source), feed.installed(root), let receipt = feed.receipt(root),
                  try ConnectorTiming.load(root)[source]?.enabled != false else { throw unavailable }
            return receipt.wechatScope ?? WeChatImportScope()
        default: return nil
        }
    }

    // The caller must first pass the original connector's grant and projection
    // checks. Revalidate the chat selection after reading the independent DB.
    static func visibleResults(root: URL, source: String, start: Date, end: Date,
                               matching query: String = "") throws -> [MediaCommittedResult] {
        guard isMultimodalEnabled(source: source, root: root),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("oddot/" + filename).path)
        else { return [] }
        let selection = try scope(source: source, root: root)
        let items = try committedResults(root: root, source: source, start: start, end: end,
                                         wechatScope: selection, matching: query)
        guard !items.isEmpty else { return [] }
        guard try scope(source: source, root: root) == selection,
              source != "wechat" || WeChatSnapshot.permitted(root),
              isMultimodalEnabled(source: source, root: root) else { throw unavailable }
        return try MemoryTools.visibleFeishuMedia(items, source: source, root: root)
    }

    private static func includes(_ key: String, source: String, scope: WeChatImportScope) -> Bool {
        guard !key.isEmpty else { return false }
        let kind: WeChatConversation.Kind
        if key.hasSuffix("@chatroom") { kind = .group }
        else if source == "wechat" || key.hasPrefix("id:wxid_") || key == "id:filehelper" { kind = .direct }
        else { kind = .unknown }
        return scope.includes(key, kind: kind)
    }

    static func committedResults(root: URL, source: String, start: Date, end: Date,
                                 wechatScope: WeChatImportScope? = nil) throws -> [MediaCommittedResult] {
        try committedResults(root: root, source: source, start: start, end: end, wechatScope: wechatScope, matching: "")
    }

    private static func committedResults(root: URL, source: String, start: Date, end: Date,
                                         wechatScope: WeChatImportScope?, matching query: String) throws -> [MediaCommittedResult] {
        guard start < end else { return [] }
        return try database(root, missing: []) { db in
            var items = [MediaCommittedResult]()
            let sql = """
                SELECT source_ref,pack,media_kind,message_time_ms,chat_title,sender,mine,direct_key,scope_key,extracted_text
                FROM results WHERE source=? AND committed_batch_id IS NOT NULL
                AND message_time_ms>=? AND message_time_ms<? ORDER BY message_time_ms,source_ref,pack
                """
            let lower = String(Int64(floor(start.timeIntervalSince1970 * 1000)))
            let upper = String(Int64(ceil(end.timeIntervalSince1970 * 1000)))
            try db.run(sql, [source, lower, upper]) { s in
                let date = Date(timeIntervalSince1970: sqlite3_column_double(s, 3) / 1000)
                guard start <= date, date < end else { return }
                let key = text(s, 8)
                if let wechatScope, source == "wechat" || source == "wechat-export",
                   !includes(key, source: source, scope: wechatScope) { return }
                let direct = text(s, 7)
                let item = MediaCommittedResult(
                    sourceRef: text(s, 0), pack: text(s, 1), mediaKind: text(s, 2), messageDate: date,
                    chatTitle: text(s, 4), sender: text(s, 5),
                    mine: sqlite3_column_type(s, 6) == SQLITE_NULL ? nil : sqlite3_column_int(s, 6) == 1,
                    directKey: direct.isEmpty ? nil : direct, scopeKey: key, extractedText: text(s, 9))
                if query.isEmpty || item.extractedText.localizedCaseInsensitiveContains(query)
                    || item.title.localizedCaseInsensitiveContains(query) { items.append(item) }
            }
            return items
        }
    }

    static func cachedText(root: URL, source: String, sourceRef: String) -> String? {
        cachedText(root: root, source: source, refs: [sourceRef])[sourceRef]
    }

    // One indexed lookup per projection batch instead of reopening SQLite for
    // every photo in a long conversation. Staged text never enters a search.
    static func cachedText(root: URL, source: String, refs: [String], scope: WeChatImportScope? = nil) -> [String: String] {
        (try? database(root, missing: [String: String]()) { db in
            let keys = String(decoding: try JSONEncoder().encode(refs), as: UTF8.self)
            var values = [String: String]()
            try db.run("""
                SELECT source_ref,extracted_text,scope_key FROM results WHERE source=? AND committed_batch_id IS NOT NULL
                AND source_ref IN (SELECT value FROM json_each(?)) ORDER BY source_ref,pack
                """, [source, keys]) { s in
                if let scope, !includes(text(s, 2), source: source, scope: scope) { return }
                let key = text(s, 0)
                if values[key] != nil { values[key]?.append("\n") }
                values[key, default: ""] += text(s, 1)
            }
            return values
        }) ?? [:]
    }

    static func enqueueWeChatMedia(root: URL, jobs: [WeChatMediaJob]) throws {
        guard !jobs.isEmpty else { return }
        let inserted = try database(root, access: .write, missing: false) { db in
            try db.exec("BEGIN IMMEDIATE")
            let enqueued = String(Int64(Date().timeIntervalSince1970 * 1000))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            for job in jobs {
                let bytes = try encoder.encode(job.locator)
                let locator = String(decoding: bytes, as: UTF8.self)
                let hash = DreamInputs.hex(SHA256.hash(data: bytes))
                let identity = "wechat\0\(job.sourceRef)\0\(job.pack)\0\(hash)"
                let id = DreamInputs.hex(SHA256.hash(data: Data(identity.utf8)).prefix(16))
                guard let ms = Int64(exactly: Double(job.locator.time) * 1000) else { continue }
                try db.run("""
                    INSERT OR IGNORE INTO jobs(job_id,source,source_ref,pack,media_kind,locator_json,message_time_ms,
                        chat_title,sender,mine,direct_key,scope_key,status,attempts,enqueued_at)
                    SELECT ?1,'wechat',?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,'pending',0,?12
                    WHERE NOT EXISTS(SELECT 1 FROM results WHERE source='wechat' AND source_ref=?2 AND pack=?3)
                    """, [id,
                          job.sourceRef, job.pack, job.mediaKind, locator, String(ms), job.chatTitle, job.sender,
                          job.mine.map { $0 ? "1" : "0" }, job.directKey, job.locator.peer, enqueued])
            }
            try db.exec("COMMIT")
            return sqlite3_total_changes(db.db) > 0
        }
        if inserted { NotificationCenter.default.post(name: .init("oddot.mediaQueue.kick"), object: nil) }
    }

    static func committedWatermark(root: URL, source: String) -> String? {
        try? database(root, missing: nil as String?) { db in
            var result: String?
            try db.run("SELECT max(committed_batch_id),count(*) FROM results WHERE source=? AND committed_batch_id IS NOT NULL",
                       [source]) { s in
                if sqlite3_column_int64(s, 1) > 0 { result = "b\(sqlite3_column_int64(s, 0)):c\(sqlite3_column_int64(s, 1))" }
            }
            return result
        }
    }

    static func clearSource(root: URL, source: String) throws {
        try database(root, access: .write, missing: ()) { db in
            try db.exec("BEGIN IMMEDIATE")
            try db.run("DELETE FROM jobs WHERE source=?", [source])
            try db.run("DELETE FROM results WHERE source=?", [source])
            try db.exec("COMMIT")
        }
    }

    struct State: Sendable {
        var pending = 0, processing = 0, staged = 0
        var nextRetry = 0.0, lastResult = 0.0, lastBatch = 0.0, started = 0.0

        func delay(at now: Date) -> TimeInterval? {
            guard staged > 0 else { return nil }
            if pending == 0 && processing == 0 { return 0 }
            let quiet = lastResult + 90
            let deadline = staged >= 50 ? min(quiet, lastBatch + 30) : quiet
            return max(0, deadline - now.timeIntervalSince1970)
        }
    }

    static func state(root: URL) throws -> State {
        try database(root, access: .coordinate, missing: State(), state)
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
                   (SELECT max(started_at) FROM jobs WHERE status='processing')
            FROM results WHERE committed_batch_id IS NULL
            """) { s in
            value.pending = Int(sqlite3_column_int64(s, 0))
            value.processing = Int(sqlite3_column_int64(s, 1))
            value.nextRetry = sqlite3_column_double(s, 2)
            value.staged = Int(sqlite3_column_int64(s, 3))
            // The Python worker stores retry_at in seconds and event/receipt times in milliseconds.
            value.lastResult = max(sqlite3_column_double(s, 4), sqlite3_column_double(s, 5)) / 1000
            value.lastBatch = sqlite3_column_double(s, 6) / 1000
            value.started = sqlite3_column_double(s, 7) / 1000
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
            let current = try state(db)
            guard current.staged > 0, gate == nil || current.delay(at: now) == 0 else { return (batch, 0) }
            guard batch >= 0, batch < Int.max else { throw unavailable }
            let id = String(batch + 1), time = String(Int64(now.timeIntervalSince1970 * 1000))
            try db.run("UPDATE results SET committed_batch_id=?,committed_at=? WHERE committed_batch_id IS NULL",
                       [id, time])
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
    private let runner: Runner
    private let busy: Busy
    private var observers = Set<AnyCancellable>()
    private var root: URL?
    private var drain: Task<Void, Never>?
    private var wake: Task<Void, Never>?
    private var again = false
    private var removals = [String: Task<Void, Never>]()
    private var backoff = 1.0

    init(clock: @escaping @Sendable () -> Date = { Date() },
         busy: @escaping Busy = { DreamRuntime.shared.busy },
         runner: @escaping Runner = { try await MediaQueueRuntime.runPython($0) }) {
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
        let clear = Notification.Name("oddot.mediaQueue.clearSource")
        for name in [Notification.Name("oddot.mediaQueue.kick"), Notification.Name("oddot.multimodal.changed"),
                     clear, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] note in
                let source = note.userInfo?["source"] as? String
                Task { @MainActor [weak self] in
                    guard let self, self.root == root else { return }
                    if name == clear {
                        guard let source, !source.isEmpty else { return }
                        self.clear(source, root: root)
                    } else {
                        self.kick()
                    }
                }
            }.store(in: &observers)
        }
        kick()
    }

    func stop() {
        observers.removeAll()
        root = nil
        wake?.cancel()
        wake = nil
        // Keep the slot occupied until its child has actually exited.
        drain?.cancel()
        for task in removals.values { task.cancel() }
        removals.removeAll()
        again = false
        backoff = 1
    }

    private static func updated() {
        NotificationCenter.default.post(name: .init("oddot.mediaQueue.updated"), object: nil)
    }

    // Python finishes only a still-claimed job. Delete that claim immediately
    // on disconnect without terminating a decoder working on another source.
    private func clear(_ source: String, root: URL) {
        guard removals[source] == nil else { return }
        removals[source] = Task.detached(priority: .utility) { [weak self] in
            var delay = 1
            while !Task.isCancelled {
                do {
                    try MediaQueueStore.clearSource(root: root, source: source)
                    break
                } catch {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    delay = min(delay * 2, 60)
                }
            }
            await self?.didClear(source, root: root)
        }
    }

    private func didClear(_ source: String, root: URL) {
        guard self.root == root, !Task.isCancelled else { return }
        removals[source] = nil
        Self.updated()
        kick()
    }

    func kick() {
        guard let root else { return }
        wake?.cancel()
        wake = nil
        guard drain == nil else { again = true; return }
        again = false
        drain = Task.detached(priority: .utility) { [weak self, clock, runner, busy] in
            do {
                let delay = try await Self.step(root: root, clock: clock, runner: runner, busy: busy)
                await self?.finished(delay: delay)
            } catch {
                await self?.finished(delay: nil, failed: !Task.isCancelled)
            }
        }
    }

    private func finished(delay: TimeInterval?, failed: Bool = false) {
        drain = nil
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
                                         runner: Runner, busy: @escaping Busy) async throws -> TimeInterval? {
        try Task.checkCancellation()
        let state = try MediaQueueStore.state(root: root)
        let now = clock()
        var delay = state.delay(at: now)
        if delay == 0 {
            delay = try await publish(root: root, now: now, busy: busy) ? nil : 5
        }
        // Only the backend may reclaim a processing lease after a crash.
        if state.processing > 0 && now.timeIntervalSince1970 - state.started <= 300 { return min(delay ?? 10, 10) }
        guard state.pending > 0 || state.processing > 0 else { return delay }
        let retry = state.processing > 0 ? 0 : state.nextRetry - now.timeIntervalSince1970
        guard retry <= 0 else { return min(delay ?? retry, retry) }

        // A slow decoder must not postpone a quiet-window commit indefinitely.
        let timer = delay.map { seconds in
            Task {
                try await Task.sleep(for: .seconds(min(seconds, 90)))
                try Task.checkCancellation()
                _ = try await publish(root: root, now: clock(), busy: busy)
            }
        }
        defer { timer?.cancel() }
        try Task.checkCancellation()
        try await runner(root)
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

    private nonisolated static func runPython(_ root: URL) async throws {
        let resources = ConnectorRuntime.resources
        let process = Process()
        process.executableURL = resources.appendingPathComponent("python/bin/python3.12")
        process.currentDirectoryURL = resources.appendingPathComponent("modules")
        process.arguments = ["-B", "-m", "oddot_connectors.media_queue", "drain",
                             "--data-home", root.path, "--limit", "1"]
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
