import Foundation

/// A successful connector refresh is a hint to inspect local data, not a
/// request to start a model. Store neither document bodies nor account names.
struct DreamImportOffer: Identifiable, Equatable, Sendable {
    static let threshold = 1_000
    let id: String
    let source: String
    let title: String
    let count: Int
}

struct DreamImportMonitor: Codable, Sendable {
    struct Notice: Codable, Sendable {
        let id: String
        let count: Int
    }

    struct Inspection: Sendable {
        var offers: [DreamImportOffer] = []
        var unavailable = Set<String>()
    }

    struct Observation: Codable, Sendable {
        var revision: String
        var pending: Set<String>
        var notice: Notice?
    }

    private(set) var sources: [String: Observation] = [:]

    private static func file(_ home: URL) -> URL {
        DreamHistory.file(home).deletingLastPathComponent().appendingPathComponent("import-observations-v1.json")
    }

    static func read(_ home: URL) throws -> Self {
        let url = file(home)
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: LocalConnector.read(url, max: 64 * 1024 * 1024))
    }

    func save(_ home: URL) throws {
        let url = Self.file(home)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count <= 64 * 1024 * 1024 else { throw MemoryTools.Issue.unavailable }
        try Task.checkCancellation()
        try bytes.write(to: url, options: .atomic)
    }

    // The UI only touches this tiny per-profile file. A slow background count
    // finishing after a click must never overwrite the user's answer.
    private static func answersURL(_ home: URL) -> URL {
        file(home).deletingLastPathComponent().appendingPathComponent("import-responses-v1.json")
    }
    static func answers(_ home: URL) throws -> [String: String] {
        let url = answersURL(home)
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: LocalConnector.read(url, max: 1_048_576))
    }
    static func acknowledge(_ offer: DreamImportOffer, home: URL) throws {
        var handled = try answers(home)
        handled[offer.source] = offer.id
        try JSONEncoder().encode(handled).write(to: answersURL(home), options: .atomic)
    }

    /// Exclude both committed history and rows previously observed in a
    /// smaller sync. A second 500-row sync must not turn the first 500 into
    /// a 1,000-row import. Edits to existing rows remain eligible at Dream time.
    mutating func observe(_ rows: [DreamEvidence], source: String, title: String, revision: String,
                          history: DreamHistory) -> DreamImportOffer? {
        let previous = sources[source]
        guard previous?.revision != revision else { return nil }
        let pending = Set(rows.lazy.filter {
            $0.source == source && history.seen[$0.ref] == nil && !history.held($0)
        }.map(\.ref))
        let count = pending.subtracting(previous?.pending ?? []).count
        var notice: Notice?
        if count >= DreamImportOffer.threshold {
            let id = DreamCompletion.digest(Data((source + "\u{0}" + revision).utf8))
            notice = Notice(id: id, count: count)
        } else if let old = previous?.notice, let prior = previous?.pending,
                  history.importRevisions?[source] != previous?.revision,
                  pending.intersection(prior).count >= old.count {
            notice = old
        }
        sources[source] = Observation(revision: revision, pending: pending, notice: notice)
        return notice.map { DreamImportOffer(id: $0.id, source: source, title: title, count: $0.count) }
    }

    static func inspect(_ imports: DreamImports, names: [String: String], authorized: Set<String>, history: DreamHistory,
                        home: URL, root: URL, sessions: URL?, now: Date) throws -> Inspection {
        var state = try read(home)
        var result = Inspection()
        var dirty = false
        // Keep an unanswered notice through an app restart, even if its
        // window was hidden. Replies and already-committed batches stay quiet.
        for id in names.keys.sorted() {
            try Task.checkCancellation()
            guard let revision = imports.revisions[id], let title = names[id],
                  history.importRevisions?[id] != revision else { continue }
            if state.sources[id]?.revision == revision, let saved = state.sources[id] {
                if let info = saved.notice,
                   saved.pending.lazy.filter({ history.seen[$0] == nil && history.heldRefs?.contains($0) != true })
                       .prefix(info.count).count == info.count {
                    result.offers.append(.init(id: info.id, source: id, title: title, count: info.count))
                }
                continue
            }
            // Process one source at a time; a failed reader may retry the same receipt.
            let batch = try DreamInputs.imported(root: root, sessions: sessions, sources: [id],
                                                 before: now, history: history, referencesOnly: true, authorized: authorized)
            guard batch.unavailable.isEmpty else { result.unavailable.insert(id); continue }
            if let notice = state.observe(batch.rows, source: id, title: title, revision: revision, history: history) {
                result.offers.append(notice)
            }
            dirty = true
        }
        if dirty { try state.save(home) }
        return result
    }
}

extension DreamInputs {
    /// Reuse the authorized, filtered connector projections for both the count
    /// and the eventual backfill. Do not read the entire desktop journal.
    static func imported(root: URL, sessions: URL?, sources: Set<String>, before end: Date,
                         history: DreamHistory, referencesOnly: Bool = false,
                         changedTables: Set<String>? = nil, authorized: Set<String> = []) throws -> DreamInputBatch {
        // A mirror may refresh without the original source. Use visible native
        // IDs to suppress copies, without adding their records to this import.
        var lookup = sources
        if sources.contains("orca") { lookup.formUnion(authorized.intersection(["codex", "claude", "antigravity"])) }
        if sources.contains("zoom") || sources.contains("tencent-meeting") {
            lookup.formUnion(authorized.intersection(["calendar", "usage"]))
            if sources.contains("tencent-meeting") && authorized.contains("zoom") { lookup.insert("zoom") }
        }
        var batch = try read(root: root, sources: lookup, start: .distantPast, end: end,
                             importHistory: history, changedWeChatTables: changedTables,
                             referencesOnly: referencesOnly, lookupOnly: lookup.subtracting(sources))
        batch.unavailable.removeAll { !sources.contains($0) }
        batch.undated = batch.undated.filter { sources.contains($0.key) }
        let agents = sources.intersection(["codex", "claude", "orca"])
        if !agents.isEmpty {
            let messages = try userMessages(root: sessions ?? root, sources: agents, start: .distantPast, end: end,
                                            importHistory: history, referencesOnly: referencesOnly, mirrorSources: authorized)
            batch.rows += messages.rows
            batch.undated.merge(messages.undated, uniquingKeysWith: +)
            batch.unavailable = Array(Set(batch.unavailable + messages.unavailable)).sorted()
            batch.clipped += messages.clipped
        }
        if !referencesOnly {
            batch.rows.sort { $0.date == $1.date ? $0.ref < $1.ref : $0.date < $1.date }
        }
        return batch
    }
}
