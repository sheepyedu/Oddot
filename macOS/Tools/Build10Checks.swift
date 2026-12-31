import Foundation
import SQLite3

#if !ODDOT_MEMORY_TEST || !ODDOT_ASSISTANT_FIXTURE
#error("Use check-build10.sh with synthetic data only")
#endif

@main @MainActor enum Build10Checks {
    typealias Object = [String:Any]
    struct Failure: Error { let label: String }
    static func expect(_ ok: Bool, _ label: String) throws {
        if !ok { throw Failure(label: label) }
    }

    static func main() async {
        DreamHarness.runIfRequested()
        do {
            let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
            guard home.path.contains("/OddotBuild10."), home.lastPathComponent.hasPrefix("profile-") else {
                throw Failure(label:"isolation")
            }
            try timeline()
            if CommandLine.arguments.contains("--timeline-only") { return }
            try lookups()
            try await Build10LongNoteChecks.run(home.appendingPathComponent("long-notes"))
            try await Build10ProjectChecks.run(home.appendingPathComponent("projects"))
            try await Build10HistoryChecks.run(home.appendingPathComponent("history"))
            try await Build10AttachmentChecks.run(home.appendingPathComponent("attachments"))
            print("PASS", OddotEdition.bundleID, "Build 10 regression")
        } catch {
            print("FAIL", OddotEdition.bundleID, error)
            exit(1)
        }
    }

    static func lookups() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var desk = PersonalDesk()
        let proposed = TodoCompletionProposal(signature:"check",at:date,reason:"Delivered",sources:[])
        var task = MemoryRecord(title:"Restricted",body:"",category:.tasks,isPrivate:true,state:2)
        let project = MemoryRecord(title:"A",body:"",category:.projects,links:[task.id,task.id],finishProposal:proposed)
        let other = MemoryRecord(title:"B",body:"",category:.projects,finishProposal:proposed)
        let free = MemoryRecord(title:"C",body:"",category:.projects,finishProposal:proposed)
        var records = [project,other,free]
        let before = ArchiveSuggestion.pending(records,desk)
        try expect(before.count == 3 && task.related(in:records) == [project], "one-sided edge")
        task.links = [other.id,UUID()]
        try expect(task.related(in:[other,free,project]) == [other,project], "scope, order and duplicates")
        try expect(task.related(in:[]) == [], "empty scope")
        records.append(task)
        do {
            try ArchiveSuggestion.resolve(before,complete:true,rows:&records,desk:&desk,at:date)
            throw Failure(label:"accepted an outdated proposal")
        } catch DreamTransaction.Failure.conflict {}
        try expect(ArchiveSuggestion.pending(records,desk).map(\.id) == [.project(free.id)], "both directions")
        var stale = records
        try expect(TaskSync.clearObsoleteSuggestions(&stale) &&
                   stale.filter { $0.finishProposal != nil }.map(\.id) == [free.id], "withdraw stale proposals")
        records[3].frozenAt = date
        try expect(ArchiveSuggestion.pending(records,desk) == before && !TaskSync.clearObsoleteSuggestions(&records), "frozen")
        records[3].frozenAt = nil
        records[3].state = 4
        try expect(ArchiveSuggestion.pending(records,desk) == before && !TaskSync.clearObsoleteSuggestions(&records), "done")
        let mirror = DreamTaskPairIndex.projectIDs(in: ["p":project,"t":task], ids: [task.id:"t",project.id:"p"])
        try expect(mirror[task.id] == ["p"], "project-only edge visible to inventory")
        let todo = JournalTodo(text:"paired")
        var direct = JournalTodo(id:task.id,text:"same ID")
        let muted = MemoryRecord(title:"muted",body:"",category:.tasks)
        let done = MemoryRecord(title:"done",body:"",category:.tasks,state:4)
        let pairs = [TaskPair(muted,todo:todo.id,fromTodo:false,muted:true),
                     TaskPair(done,todo:todo.id,fromTodo:false), TaskPair(task,todo:todo.id,fromTodo:false),
                     TaskPair(task,todo:direct.id,fromTodo:false)]
        let index = DreamTaskPairIndex(pairs)
        try expect(index.taskID(for:todo) == done.id && index.pairedTaskIDs == [muted.id,done.id,task.id], "non-muted pair precedence")
        direct.privateTaskID = UUID()
        try expect(index.taskID(for:direct) == direct.privateTaskID, "private task precedence")
        for _ in 0..<32 {
            let todos = ["t1":direct,"t2":todo,"t3":JournalTodo(id:done.id,text:"direct")]
            let origins = index.origins(in:todos)
            for id in [task.id,done.id,muted.id] {
                let key = pairs.first { $0.task == id && $0.muted != true }?.todo
                let expected = todos.first { $0.value.id == key || $0.value.id == id }?.key
                try expect(origins[id] == expected,"catalog order")
            }
        }
        print("PASS scoped relations, archive revalidation, task pairing and catalog parity")
    }

    static func timeline() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for:Date(timeIntervalSince1970:1_783_000_000))
        let previous = calendar.date(byAdding:.day,value:-1,to:today)!
        let end = today.addingTimeInterval(3600)
        let input:[(String,String?)] = [("mail","a"),("notes",nil),("notes","b"),("mail","a"),
                                      ("notes","b"),("notes","b"),("mail","a")]
        let rows = input.enumerated().map { i, pair in
            DreamEvidence(ref:DreamInputs.reference(pair.0,"probe-\(i)"),source:pair.0,
                          date:(i<3 ? previous:today).addingTimeInterval(Double(i+1)*60),
                          title:pair.0,text:"test \(i)",mine:false,directKey:pair.1)
        }
        let changes = rows.dropLast().map { row in
            DreamDeltaIndex.DeltaItem(ref:row.ref,source:row.source,occurred:row.date,discovered:end,
                changeKind:.new,isLate:false,signature:DreamStamp.signature(row),revision:nil)
        }
        let index = try DreamDeltaIndex.build(rows:rows,deltas:changes,end:end,coverage:[])
        defer { index.cleanUp() }
        func probe(_ args:Object, _ key:String, _ expected:[String], _ next:Int? = nil) throws {
            let page = try DreamDeltaReader.query(file:index.file,method:"timeline_overview",args:args)
            guard let items = page["items"] as? [Object] else { throw Failure(label:"timeline items") }
            let got = items.map { ($0[key] as? String ?? "")+"="+String($0["count"] as? Int ?? -1) }
            try expect(got == expected && page["next_offset"] as? Int == next, "bad group \(key) \(got)")
        }
        for collision in [false,true] {
            if collision {
                // A future schema may introduce an unrelated event.bucket column.
                // Mutate only the disposable fixture, then reopen read-only.
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:index.file.path)
                var db: OpaquePointer?
                guard sqlite3_open_v2(index.file.path,&db,SQLITE_OPEN_READWRITE,nil) == SQLITE_OK else { throw Failure(label:"fixture database") }
                let result = sqlite3_exec(db,"ALTER TABLE event ADD COLUMN bucket TEXT NOT NULL DEFAULT 'common'",nil,nil,nil)
                sqlite3_close(db)
                try expect(result == SQLITE_OK, "add collision column")
                try FileManager.default.setAttributes([.posixPermissions:0o400],ofItemAtPath:index.file.path)
            }
            try probe([:],"day",[DreamHistory.stamp(previous)+"=3",DreamHistory.stamp(today)+"=3"])
            try probe(["group_by":"source"],"source",["mail=2","notes=4"])
            try probe(["group_by":"conversation"],"topic",["g3=3","g1=2","g2=1"])
            try probe(["group_by":"people"],"topic",["g3=3","g1=2"])
            try probe(["scope":"all","group_by":"source","order":"volume","limit":1],"source",["notes=4"],1)
            try probe(["scope":"all","group_by":"source","order":"volume","limit":1,"offset":1],"source",["mail=3"])
        }
        print("PASS 12 timeline probes",TimeZone.current.identifier)
    }
}
