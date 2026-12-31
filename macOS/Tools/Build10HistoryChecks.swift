import Foundation

@MainActor enum Build10HistoryChecks {
    enum Failure: Error { case failed(String), cancel }
    static func check(_ pass: Bool, _ label: String) throws {
        if !pass { throw Failure.failed(label) }
    }

    static func run(_ root: URL) async throws {
        let base = root.appendingPathComponent("project-history-" + UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: base) }
        let home = base.appendingPathComponent("desktop")
        let folder = base.appendingPathComponent("memory")
        let file = folder.appendingPathComponent("library-v1.json")
        let app = OddotStore(dataFolder: home)
        let library = MemoryStore(folder: folder)
        app.homeAccess = .full
        library.onActivity = { [weak app] changes in app?.desk.record(changes) }
        var row = MemoryRecord(title: "复核项目", body: "样机复核阶段", category: .projects,
                               fields: ["2": "试点 6 家"])
        let id = row.id
        func history() -> [ProjectRevision] { library.projectHistory(for: id) }
        func evidence() throws -> [DreamEvidence] {
            try OddotActivityConnector.read(root: base, start: Date().addingTimeInterval(-3600),
                                            end: Date().addingTimeInterval(5))
        }
        func text(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }
        func patch(_ value: String, app: OddotStore, store: MemoryStore) throws {
            guard let item = store.records.first(where: { $0.id == id }) else { throw Failure.failed("missing row") }
            _ = try AssistantEdits.apply(name: "memory_update",
                args: ["id": id.uuidString, "expectedRevision": AssistantEdits.revision(item), "fields": ["2": value]],
                app: app, memories: store)
        }

        try check(library.save(row) && history().isEmpty, "creation should not invent a comparison")
        let legacy = OddotChange(target: id, area: "memory", action: "修改项目", details: ["内容"])
        let old = try JSONDecoder().decode(OddotChange.self, from: JSONEncoder().encode(legacy))
        app.desk.record([old])
        row.fields["2"] = "试点 7 家"
        try check(library.save(row), "progress-only edit")
        guard let change = app.desk.activity?.last, let first = history().first else { throw Failure.failed("edit") }
        try check(change.details == ["进度与里程碑"] && change.fieldIDs == [2] && !change.viaAssistant,
                  "field number and label")
        try check(first.id == change.id && first.differences == [.init(id: "2", before: "试点 6 家", after: "试点 7 家")]
                  && !history().contains { $0.id == old.id }, "one exact comparison, no fabricated legacy value")
        let events = try evidence()
        try check(events.contains { $0.ref == change.evidenceRef && $0.text.contains("进度与里程碑")
            && $0.displayDetail(true).contains("Progress & milestones") && !$0.text.contains("试点") },
            "localized evidence contains labels only")
        let exposed = try text(home.appendingPathComponent("desk-v1.json"))
        try check(!exposed.contains("试点") && !exposed.contains("样机") && !exposed.contains("localProjectHistory"),
                  "shared desk excludes values")
        let reader = MemoryTools(root: base, includePrivate: true, sources: [])
        let response = reader.invoke(["name": "memory_get", "arguments": ["id": id.uuidString]])
        let reply = String(decoding: try JSONSerialization.data(withJSONObject: response), as: UTF8.self)
        let payload = String(decoding: try JSONEncoder().encode(library.allRecords), as: UTF8.self)
        try check(reply.contains("试点 7 家") && !reply.contains("试点 6 家") && !payload.contains("试点 6 家"),
                  "MCP and ordinary record serialization have only current values")
        let restored = MemoryStore(folder: folder)
        try check(restored.projectHistory(for: id) == history() && restored.matchesSavedLibrary(), "relaunch")
        try check(library.save(row) && history().count == 1 && app.desk.activity?.last?.id == first.id, "no-op")
        try check(restored.projectHistory(for: id).isEmpty, "stale reader cannot show a replaced library")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try check(history().isEmpty, "unsafe permissions hide previous values")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try check(history() == [first], "owner-only permissions")
        let damaged = base.appendingPathComponent("damaged")
        try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
        let badFile = damaged.appendingPathComponent("library-v1.json")
        let badData = try text(file).replacingOccurrences(of: "试点 6 家", with: "unexpected")
        try Data(badData.utf8).write(to: badFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: badFile.path)
        let bad = MemoryStore(folder: damaged)
        try check(!bad.error && bad.records == library.records && bad.projectHistory(for: id).isEmpty
            && bad.save(row), "corrupt comparison discarded without losing project")
        var broken = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String: Any]]
        broken[0]["localProjectHistory"] = "invalid"
        try JSONSerialization.data(withJSONObject: broken).write(to: badFile)
        let missing = MemoryStore(folder: damaged)
        try check(!missing.error && missing.records == library.records && missing.projectHistory(for: id).isEmpty,
                  "malformed optional history ignored")
        var malformed = row
        malformed.fields["sensitive-key"] = "sensitive-value"
        let other = OddotChange.memoryChanges([row], [malformed], assistant: false)
        try check(other.first?.details == ["其他字段"] && other.first?.fieldIDs == nil, "unknown keys are redacted")
        row.fields["0"] = "完成验收"
        row.fields["2"] = "试点 8 家"
        row.body = "进入复核"
        try check(library.save(row) && app.desk.activity?.last?.details == ["正文", "目标与验收", "进度与里程碑"]
            && history().first?.differences.map(\.id) == ["正文", "0", "2"], "multi-field order and body")
        try patch("", app: app, store: library)
        try check(history().first?.differences == [.init(id: "2", before: "试点 8 家", after: "")]
                  && history().first?.viaAssistant == true && app.desk.activity?.last?.id == history().first?.id,
                  "assistant cleared field")

        let snapshot = history()
        do {
            try DreamTransaction.commit(app: app, library: library) { shadow, store in
                try patch("canceled", app: shadow, store: store)
                throw Failure.cancel
            }
            throw Failure.failed("cancellation accepted")
        } catch Failure.cancel {}
        try check(history() == snapshot && library.matchesSavedLibrary(), "rollback")
        try DreamTransaction.commit(app: app, library: library) { shadow, store in
            try patch("transient", app: shadow, store: store)
            try patch("confirmed", app: shadow, store: store)
            try DreamHistory().save(shadow.home)
        }
        let final = history()
        try check(final.count == snapshot.count + 1 && final.first?.viaAssistant == true
            && final.first?.differences == [.init(id: "2", before: "", after: "confirmed")]
            && final.first?.id == app.desk.activity?.last?.id, "one transaction, one final comparison")
        let latest = try text(file)
        try check(!latest.contains("transient") && !latest.contains("canceled")
            && MemoryStore(folder: folder).projectHistory(for: id) == final, "transaction relaunch")

        row = library.records[0]
        row.isPrivate = true
        try check(library.save(row) && history().isEmpty, "private revocation")
        let masked = try evidence()
        try check(!masked.contains { $0.ref == change.evidenceRef } && !(try text(file)).contains("试点 6 家"),
                  "protected edits vanish from reads and local storage")
        row.isPrivate = false
        try check(library.save(row) && history().isEmpty, "no resurrection after unprotect")
        try check(try !evidence().contains { $0.ref == change.evidenceRef || $0.ref == old.evidenceRef },
                  "project labels are also revoked after making public again")
        row.fields["2"] = "after"
        try check(library.save(row) && history().count == 1, "fresh history")
        row.frozenAt = Date()
        try check(library.commitConsolidation([row]) && history().isEmpty, "freeze revocation")
        row.frozenAt = nil
        try check(library.commitConsolidation([row]) && history().isEmpty, "thaw cannot restore prior values")
        for i in 0...ProjectRevision.perProject {
            row.fields["2"] = "retention-\(i)"
            try check(library.save(row), "retention save")
        }
        try check(history().count == ProjectRevision.perProject && MemoryStore(folder: folder).projectHistory(for: id) == history(),
                  "retention and restart")
        let lastRef = app.desk.activity?.last?.evidenceRef
        try check(library.remove(id) && history().isEmpty && !(try text(file)).contains("retention-"), "delete")
        row.title = "新项目"
        try check(library.save(row) && history().isEmpty, "id reuse after removal")
        try check(try !evidence().contains { $0.ref == lastRef }, "old event cannot name a recycled UUID")
        print("PASS J45 project field history, permissions, no external values, transaction and retention")
    }
}
