import Foundation

/// Only test-profile documents and synthetic event IDs. No connector, network or provider.
@MainActor enum Build10ProjectChecks {
    private typealias Object = [String: Any]
    private enum Failure: Error { case check(String) }
    private static func expect(_ result: Bool, _ context: String) throws {
        guard result else { throw Failure.check(context) }
    }

    static func run(_ root: URL) async throws {
        let base = root.appendingPathComponent("project-links-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let desktop = base.appendingPathComponent("desktop")
        let folder = base.appendingPathComponent("memory")
        let app = OddotStore(dataFolder: desktop)
        let library = MemoryStore(folder: folder)
        let now = Date()
        let event = DreamEvidence(ref: String(repeating: "a", count: 24), source: "notes", date: now,
                                  title: "交付纪要", text: "北辰交付：寄送样机。南站改造：确认预算、等原文佐证。", mine: true)
        let other = DreamEvidence(ref: String(repeating: "b", count: 24), source: "notes", date: now,
                                  title: "另一次会议", text: "拟议中的纪念品。", mine: true)
        func pass() throws -> DreamPass {
            DreamPass(app, library, stage: .increment, start: now.addingTimeInterval(-60),
                      end: now.addingTimeInterval(3600), replay: true, rows: [event, other],
                      history: try DreamHistory.read(desktop), allowed: { true })
        }
        func install(_ work: DreamPass, _ response: Object) throws -> DreamEntry {
            let text = String(decoding: try JSONSerialization.data(withJSONObject: response), as: UTF8.self)
            let draft = try work.parse(text, index: ["e1": event, "e2": other])
            return try work.install(draft, all: [event, other], unavailable: []).1
        }
        func edit(_ tool: String, _ args: Object) -> Object {
            ["tool": tool, "arguments": args, "evidence": ["e1"]]
        }
        func row(_ name: String) throws -> MemoryRecord {
            guard let value = library.records.first(where: { $0.title == name }) else { throw Failure.check("missing " + name) }
            return value
        }
        func key(_ work: DreamPass, _ id: UUID) throws -> String {
            guard let result = work.records.first(where: { $0.value.id == id }) else { throw Failure.check("missing key") }
            return result.key
        }
        func owned(_ task: String, _ project: UUID) throws -> Bool {
            let item = try row(task)
            return TopicIndex(library.records)[item].filter { $0.category == .projects }.map(\.id) == [project]
        }
        var north = MemoryRecord(title: "北辰交付", body: "第一期", category: .projects, state: 1)
        north.finishProposal = TodoCompletionProposal(signature: "old", at: now, reason: "已完成", sources: ["notes"])
        let second = MemoryRecord(title: "南站改造", body: "调整预算", category: .projects)
        let hidden = MemoryRecord(title: "独立私密项目", body: "", category: .projects, isPrivate: true)
        let privateTask = MemoryRecord(title: "不外发", body: "", category: .tasks, isPrivate: true)
        let frozen = MemoryRecord(title: "旧档案", body: "", category: .projects, frozenAt: now)
        let closed = MemoryRecord(title: "已结束项目", body: "", category: .projects, state: 3)
        let unrelated = MemoryRecord(title: "知识", body: "", category: .knowledge)
        try expect(library.commitConsolidation([north, second, hidden, privateTask, frozen, closed, unrelated]), "seed")
        let stale = ArchiveSuggestion.pending(library.records, app.desk)
        try expect(stale.count == 1, "open archive sheet before new work")
        let work = try pass()
        let contract = DreamCompletion.Contract(key: "links", attempt: 1, kind: .organize, stage: .increment)
        let corpus = [
            DreamRow(id: "e1", collection: "event", label: event.title, body: event.text, source: event.source, ref: event.ref),
            DreamRow(id: try key(work, north.id), collection: "memory", label: north.title, body: "", source: "projects")
        ]
        var staged = DreamActions()
        _ = try staged.call("todo_create", args: ["text": "寄送样机", "projectID": try key(work, north.id),
                                                 "evidence": ["e1"]], contract: contract, corpus: corpus)
        let reply = try staged.combine(["summary": "两个项目分别核对", "edits": [edit("todo_create", ["text": "确认预算"])],
                                        "relations": [[second.title, "确认预算"]]])
        try DreamCompletion.validate(reply, kind: .organize, corpus: corpus)
        let receipt = try install(work, reply)
        try expect(receipt.addedTodos == 2 && receipt.linked == 2 && app.desk.taskPairs?.count == 2, "two projects in one meeting")
        try expect(try owned("寄送样机", north.id) && owned("确认预算", second.id), "explicit and legacy ownership")
        try expect(try row(north.title).finishProposal == nil, "cancel stale suggestion inside same commit")
        do {
            try DreamTransaction.reviewArchive(stale, complete: true, app: app, library: library)
            throw Failure.check("stale sheet archived a project")
        } catch DreamTransaction.Failure.conflict {}
        let again = try pass()
        let replay = try install(again, ["edits": [edit("todo_create", ["text": "寄送样机", "projectID": try key(again, north.id)])],
                                         "relations": [["确认预算", second.title]]])
        try expect(replay.linked == 0 && app.desk.todos.count == 2, "repeat has no duplicate action or edge")
        let newBatch = try install(pass(), ["edits": [
            edit("todo_create", ["text": "安排复测", "projectID": "new:站点上线"]),
            edit("memory_create", ["title": "核对资料", "body": "交付资料", "category": "tasks", "projectID": "new:站点上线"]),
            edit("memory_create", ["title": "站点上线", "body": "安排上线", "category": "projects"]),
        ]])
        let site = try row("站点上线")
        try expect(try newBatch.linked == 2 && owned("安排复测", site.id) && owned("核对资料", site.id), "forward references")
        let meeting = try pass()
        _ = try install(meeting, ["edits": [
            edit("todo_create", ["text": "北辰交付与南站改造都提过的独立事项"]),
            edit("todo_create", ["text": privateTask.title]),
            edit("todo_create", ["text": "等原文佐证"]),
        ], "relations": [[privateTask.title, second.title]]])
        // The old action has no mirror yet. Generating one does not turn this
        // historical title-only proposal into evidence for a new assignment.
        let orphan = try install(pass(), ["edits": [Object](), "relations": [["等原文佐证", second.title]]])
        try expect(try orphan.linked == 0 && row("等原文佐证").links.isEmpty, "unpaired legacy title only")
        try DreamTransaction.syncTasks(app: app, library: library, at: now)
        try expect(!app.desk.todos.contains { $0.text == privateTask.title }, "private projection not mirrored")
        try expect(try row("北辰交付与南站改造都提过的独立事项").links.isEmpty, "no title or shared-citation guessing")
        let old = try pass()
        guard let todoKey = old.todos.first(where: { $0.value.text == "等原文佐证" })?.key else { throw Failure.check("todo key") }
        func repair(_ work: DreamPass, _ id: String, _ evidence: String, project: UUID) throws -> DreamEntry {
            try install(work, ["edits": [Object](), "patches": [
                ["id": id, "projectID": try key(work, project), "evidence": [evidence]] as Object
            ]])
        }
        let rejected = try repair(old, todoKey, "e2", project: second.id)
        try expect(try rejected.linked == 0 && row("等原文佐证").needsProjectReview == true, "unrelated citation requires review")
        let confirmed = try repair(pass(), todoKey, "e1", project: second.id)
        try expect(try confirmed.linked == 1 && owned("等原文佐证", second.id), "repair with original citation")
        var manual = try row("寄送样机")
        try expect(library.save(manual, assigning: .project(second.id)), "manual reassignment")
        let changed = try pass()
        _ = try repair(changed, key(changed, manual.id), "e1", project: north.id)
        try expect(try owned("寄送样机", second.id), "manual project retained")
        manual = try row("寄送样机")
        try expect(library.save(manual, assigning: .independent), "user selected standalone")
        _ = try install(pass(), ["edits": [Object](), "relations": [[north.title, manual.title]]])
        try expect(try row(manual.title).links.isEmpty && row(manual.title).needsProjectReview == false, "explicit standalone retained")
        var reverse = try row("确认预算")
        reverse.links.removeAll()
        var reverseProject = try row(second.title)
        reverseProject.links.append(reverse.id)
        let rest = library.allRecords.filter { $0.id != reverse.id && $0.id != second.id }
        try expect(library.commitConsolidation(rest + [reverse, reverseProject]), "legacy one-way owner")
        _ = try install(pass(), ["edits": [Object](), "relations": [[north.title, reverse.title]]])
        try expect(try owned("确认预算", second.id) && row("确认预算").links.isEmpty, "reverse-only owner wins")
        let twin = MemoryRecord(title: north.title, body: "第二期", category: .projects)
        try expect(library.commitConsolidation(library.allRecords + [twin]), "same-name project")
        let ambiguous = try install(pass(), ["edits": [edit("todo_create", ["text": "核对归属"])],
                                             "relations": [[north.title, "核对归属"]]])
        let waiting = try row("核对归属")
        let filter = TopicRefinement(project: .review)
        try expect(ambiguous.linked == 0 && waiting.links.isEmpty && filter.includes(waiting, index: TopicIndex(library.records)),
                   "ambiguous titles are visible for manual review")
        try expect(library.save(waiting, assigning: .project(twin.id)), "resolve manually by UUID")
        let test = try pass()
        _ = try install(test, ["edits": [edit("todo_create", ["text": "明确指向第二期", "projectID": try key(test, twin.id)])]])
        try expect(try owned("明确指向第二期", twin.id) && owned("核对归属", twin.id), "IDs disambiguate titles")
        for invalid in [hidden, frozen, closed, unrelated] {
            let before = app.desk.todos
            let invalidPass = try pass()
            do {
                _ = try install(invalidPass, ["edits": [edit("todo_create", ["text": "拒绝", "projectID": try key(invalidPass, invalid.id)])]])
                throw Failure.check("Dreaming invalid project accepted")
            } catch DreamCompletion.Problem.invalid_receipt {}
            do {
                _ = try AssistantChannel.execute("todo_create", args: ["text": "拒绝", "projectID": invalid.id.uuidString],
                                                 app: app, memories: library)
                throw Failure.check("Home invalid project accepted")
            } catch AssistantEdits.Failure.badLink {}
            try expect(app.desk.todos == before, "rejected requests leave no reminders")
        }
        let conflict = try pass()
        let unlinked = try install(conflict, ["edits": [
            edit("todo_create", ["text": "两个归属候选", "projectID": try key(conflict, second.id)]),
            edit("todo_create", ["text": unrelated.title])
        ], "relations": [[site.title, "两个归属候选"], [unrelated.title, second.title]]])
        try expect(try unlinked.linked == 0 && row("两个归属候选").needsProjectReview == true &&
                   library.records.first(where: { $0.id == unrelated.id })?.links.isEmpty == true,
                   "conflicting claims and category collisions do not attach an unrelated card")
        for unknown in [second.id.uuidString, "new:" + second.title, "m9999"] {
            let invalid = edit("todo_create", ["text": "拒绝裸 ID", "projectID": unknown])
            do {
                try DreamCompletion.validate(["summary": "invalid", "edits": [invalid]], kind: .organize, corpus: corpus)
                throw Failure.check("foreign or dangling project reference accepted")
            } catch is DreamInspector.Rejection {}
        }
        let task = MemoryRecord(title: "匹配已有任务", body: "保留任务正文", category: .tasks, dreamManaged: true)
        try expect(library.saveCompleteRecord(task), "existing task")
        app.assistantLibrary = library
        app.bindTaskSync(library)
        let homeArgs: Object = ["text": task.title, "projectID": site.id.uuidString]
        let created = try AssistantChannel.execute("todo_create", args: homeArgs, app: app, memories: library)
        let retried = try AssistantChannel.execute("todo_create", args: homeArgs, app: app, memories: library)
        let pair = app.desk.taskPairs?.first { $0.task == task.id }
        try expect(try created["created"] as? Bool == true && retried["changed"] as? Bool == false &&
                   pair?.todo.uuidString == created["id"] as? String && pair?.task != pair?.todo && owned(task.title, site.id),
                   "Home commits nonidentical TaskPair IDs once")
        let logged = (app.desk.activity ?? []).filter { $0.area == "todo" && $0.target == pair?.todo && $0.viaAssistant }
        try expect(logged.count == 1, "one Home activity per committed creation")
        try DreamTransaction.syncTasks(app: app, library: library, at: now)
        let reopened = OddotStore(dataFolder: desktop)
        let saved = MemoryStore(folder: folder)
        try expect(reopened.desk.taskPairs == app.desk.taskPairs && saved.allRecords == library.allRecords,
                   "project graph survives relaunch")
        print("PASS Build 10 project links / Dreaming + Home, original evidence, review, archive, privacy, persistence")
    }
}
