import Foundation

/// Synthetic local desk only. Exercise the same projection and tool paths as a live pass.
@MainActor enum Build10LongNoteChecks {
    typealias Object = [String: Any]

    static func run(_ root: URL) async throws {
        let check = Build10Checks.expect
        let home = root.appendingPathComponent("desktop")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let desk = home.appendingPathComponent("desk-v1.json")
        let start = Date(timeIntervalSince1970: 1_700_000_000), end = start.addingTimeInterval(3600)
        let key = String(Int(start.timeIntervalSince1970))
        func note(_ content: String) throws -> DreamEvidence {
            try JSONEncoder().encode(["notes": [key: content]]).write(to: desk, options: .atomic)
            let batch = try DreamInputs.read(root: root, sources: [], start: start, end: end)
            guard let row = batch.rows.first else { throw Build10Checks.Failure(label: "missing note") }
            return row
        }
        func item(_ row: DreamEvidence) -> DreamDeltaIndex.DeltaItem {
            .init(ref: row.ref, source: row.source, occurred: start, discovered: end,
                  changeKind: .updated, isLate: true, signature: DreamStamp.signature(row), revision: 1)
        }
        for pos in [2, 1600, 1601, 1702, 15102] {
            let head = String(repeating: "注", count: pos - 2)
            let before = try note(head + "13个站点")
            var history = DreamHistory()
            history.log(.init(stage: .increment, start: start, end: end, replay: true), rows: [before])
            try history.save(home)
            let after = try note(head + "11个站点")
            history = try DreamHistory.read(home)
            try check(before.ref == after.ref && history.isNew(after) && !history.isNew(before)
                      && history.stamp(for: after).revision == 1, "delta at \(pos)")
            try check(pos <= 1600 || before.text == after.text, "preview expanded")
            history.seen[after.ref] = history.stamp(for: after)
            try check(!history.isNew(after) && history.stamp(for: before).revision == 2, "retry or revert")
        }
        let prefix = String(repeating: "注", count: 1700)
        let row = try note(prefix + "更正，澈岸传感本期试点改为11个站点")
        let old = try note(prefix + "旧口径")
        let legacy = DreamEvidence(ref: row.ref, source: row.source, date: start, title: row.title,
                                   text: old.text, mine: true)
        var ledger = DreamHistory()
        ledger.seen[row.ref] = .init(at: start, signature: DreamStamp.signature(legacy), revision: 3)
        try check(!ledger.isNew(old) && ledger.isNew(row) && ledger.baselineLongNotes([old])
                  && !ledger.isNew(old) && ledger.isNew(try note(prefix + "新口径"))
                  && ledger.seen[row.ref]?.revision == 3, "legacy baseline or missed correction")
        let encoded = try DreamHarness.json(row)
        try check(!encoded.contains("澈岸传感") && encoded.contains("[节选]"), "tail in prompt")
        let delta = try DreamDeltaIndex.build(rows: [row], deltas: [item(row)], end: end, coverage: [])
        defer { delta.cleanUp() }
        let first = try FirstDreamIndex.build([row], boundary: start, end: end)
        defer { first.cleanUp() }
        let query: Object = ["query": "澈岸传感"]
        let more: Object = ["id": row.ref, "text_offset": 1500]
        for file in [delta.file, first.file] {
            func get(_ method: String, _ args: Object) throws -> Object {
                let result = file == delta.file
                    ? try DreamDeltaReader.query(file: file, method: method, args: args)
                    : try FirstDreamReader.query(file: file, method: method, args: args)
                return (result["items"] as? [Object])?.first ?? [:]
            }
            let head = try get("timeline_search", query)
            let tail = try get("evidence_get", more)
            try check(head["next_text_offset"] as? Int == 1500 && tail["next_text_offset"] == nil
                      && (tail["text"] as? String)?.contains("改为11个站点") == true, "tail readback")
        }
        try check(try DreamDeltaReader.correctionEvents(file: delta.file).first?.ref == row.ref,
                  "correction behind preview")
        do {
            let stale = try DreamDeltaIndex.build(rows: [old], deltas: [item(row)], end: end, coverage: [])
            stale.cleanUp()
            throw Build10Checks.Failure(label: "stale note admitted")
        } catch MemoryTools.Issue.unavailable {}
        let onlyRefs = try DreamInputs.read(root: root, sources: [], start: start, end: end, referencesOnly: true)
        try check(onlyRefs.rows.first?.readableText == "", "references-only exposure")
        let hidden = try note(String(prefix.prefix(1599)) + "密码 SECRETVALUE")
        let huge = try note(String(repeating: "注", count: 100_000) + "SECRETVALUE")
        let marks = try note("x" + String(repeating: "\u{301}", count: 140_000))
        try check(hidden.readGap == "redacted" && huge.readGap == "size_limit" && marks.readGap == "size_limit"
                  && [huge, hidden].allSatisfy { !$0.readableText.contains("SECRETVALUE") }, "read gap")
        let coverage = DreamCoverageBuilder.summarize(sources: ["notes"], batch: .init(rows: [huge]),
                                                       start: start, end: end, previous: nil)
        try check(coverage.first?.note == "size_limit", "missing gap reason")
        let email = try note(String(prefix.prefix(1598)) + " sample@example.com")
        try check(!email.text.contains(" s") && !email.readableText.contains("example"), "split identifier")
        try check(MemoryTools.excerpt("a@b.c+d@e.f") == "……", "adjacent emails")
        let app = OddotStore(dataFolder: root.appendingPathComponent("home-search/desktop"))
        app.desk.notes = [key: prefix + "澈岸传感本期试点改为11个站点"]
        let args: Object = ["query": "澈岸传感", "day": DreamHistory.stamp(start)]
        let result = try await DreamingEngine.evidence(args, app: app, selection: [])
        let text = (result["items"] as? [Object])?.first?["text"] as? String ?? ""
        try check(text.contains("改为11个站点") && text.hasSuffix(" [节选]"), "Home tail search")
        app.homeAccess = .memory
        do {
            _ = try await DreamingEngine.evidence(args, app: app, selection: [])
            throw Build10Checks.Failure(label: "revoked Home access")
        } catch MemoryTools.Issue.unavailable {}
        print("PASS long notes: boundaries, retry, revert, migration, search, pagination, version, privacy")
    }
}
