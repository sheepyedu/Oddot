import Foundation

#if !ODDOT_MEMORY_TEST || !ODDOT_ASSISTANT_FIXTURE
#error("Run with check-dream-corrections.sh using isolated data")
#endif

@main @MainActor enum DreamCorrectionChecks {
    typealias Object = [String: Any]
    struct Failure: Error { let label: String }
    static func expect(_ ok: Bool, _ label: String) throws { if !ok { throw Failure(label: label) } }
    static let raw = """
        12 月 30 日走访台账补件 CA-922。澈岸传感更正本期试点站点数。去重后应为 11 个，上期基数不变。
        澈川仓配的数据不变。14 个计划巡检点另计。
        """
    static let old = "上期 8，本期 13，意向 3，付款 0，CA-347"
    static let current = "上期 8，本期 11，意向 3，付款 0，CA-922"

    static func main() async {
        DreamHarness.runIfRequested()
        do {
            let root = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
            try expect(root.path.contains("/OddotCorrections.") && root.lastPathComponent.hasPrefix("profile-"), "isolation")
            UserDefaults.standard.register(defaults: ["oddot.profile.github.disabled": true])
            try associations()
            for mode in ["unrelated", "noCard", "noPrior", "noAction", "sameRef", "partial", "bodyOnly", "fieldOnly",
                         "append", "staleFront", "wrongValue", "otherProject", "ambiguous", "pending", "patch", "samePatch"] {
                try await check(root.appendingPathComponent(mode), mode)
            }
            try await restart(root.appendingPathComponent("restart"))
            print("PASS", OddotEdition.bundleID, "correction review, MCP staging, commit, restart")
        } catch {
            print("FAIL", OddotEdition.bundleID, error)
            exit(1)
        }
    }

    static func associations() throws {
        typealias Review = DreamCorrectionReview
        func event(_ number: Int, _ text: String) -> Review.Event {
            .init(id: "e\(number)", ref: "r\(number)", text: text, date: Date(timeIntervalSince1970: Double(number)), gap: false)
        }
        func row(_ id: String, _ label: String, _ body: String) -> DreamRow {
            DreamRow(id: id, collection: "memory", label: label, body: body, source: "projects")
        }
        let project = "青海数据"
        let old = row("m", project, "上期 11，本期 13，已付款 3")
        let one = event(1, project + "本期更正为 11")
        let review = Review(events:[one], corpus:[old,row("m2", "青海", "本期 17")])
        try expect(review.required == ["m"], "nested project title")
        let match: Object = ["id":"m","event":"e1","result":"consistent","reason":"already_matches"]
        let keep = try review.evaluate(["correctionReview":[match]], audit:nil, requireDisposition:true)
        try expect(keep.first?.result == .pending, "unrelated number cannot prove consistency")
        let wrong: Object = ["id":"m","body":"本期 13，已付款 11","evidence":["e1"]]
        do {
            _ = try review.evaluate(["patches":[wrong]],audit:nil,requireDisposition:true)
            throw Failure(label:"unrelated number cannot prove an update")
        } catch is DreamInspector.Rejection {}
        let newer = event(2, project + "本期更正为 12")
        let corrected: Object = ["id":"m","body":"本期 12，已付款 3","evidence":["e2"]]
        let prior: Object = ["id":"m","event":"e1","result":"retained","reason":"newer_evidence"]
        let both = Review(events:[newer,one],corpus:[old])
        let results = try both.evaluate(["patches":[corrected],"correctionReview":[prior]],audit:nil,requireDisposition:true)
        try expect(results.map(\.result) == [.updated,.retained], "two corrections, one current fact")
        let conflict = Review.Event(id:"e3", ref:"r3", text:project + "本期更正为 15", date:newer.date, gap:false)
        let disputed = Review(events:[newer,conflict], corpus:[old])
        do {
            _ = try disputed.evaluate(["patches":[corrected]], audit:nil, requireDisposition:true)
            throw Failure(label:"conflicting simultaneous corrections must not silently overwrite")
        } catch is DreamInspector.Rejection {}
        let events = (1...50).map { event($0, project + "本期更正为 12") }
        let page = Review(events:events, corpus:[old])
        let reviews = page.events.map { ["event":$0.id,"id":"m","result":"pending","reason":"conflict"] }
        var audit = DreamAudit()
        audit.versions = ["m":DreamInspector.cardVersion(old)]
        audit.inspectedCards = ["m"]
        audit.readEvents = page.events.map(\.ref)
        let decisions = try page.evaluate(["correctionReview":reviews], audit:audit, requireDisposition:true)
        try expect(page.events.count == 48 && decisions.filter { $0.reason == "review_limit" }.count == 2,
                   "only visible obligations block submission")
    }

    static func check(_ base: URL, _ mode: String) async throws {
        let app = OddotStore(dataFolder: base.appendingPathComponent("desktop"))
        app.homeAccess = .full
        let folder = base.appendingPathComponent("memory")
        let store = MemoryStore(folder: folder)
        let now = Date(), then = now.addingTimeInterval(-7200), start = now.addingTimeInterval(-3600)
        let first = DreamInputs.reference("notes","CA-347")
        let same = mode.hasPrefix("same")
        let ref = same ? first : DreamInputs.reference("notes","CA-922")
        var a = MemoryRecord(title:"澈岸传感",body:old,category:.projects,updated:then,source:"Dreaming · notes#"+first,
                             state:1,dreamManaged:true,evidenceTrail:["notes#"+first])
        a.fields["2"] = "试点站点：13"
        let b = MemoryRecord(title: mode == "ambiguous" ? a.title : "澈川仓配",body:"上期 12，本期 15，意向 4，付款未披露",
                             category:.projects,updated:then,source:"Dreaming · notes#"+first,state:1,dreamManaged:true,evidenceTrail:["notes#"+first])
        try expect(store.commitConsolidation([a,b]),"seed")
        let prior = DreamEvidence(ref:first,source:"notes",date:then,title:"原台账",text:old,mine:true)
        let correction = DreamEvidence(ref:ref,source:"notes",date:now.addingTimeInterval(-80),title:"现场核验",
            text:raw + (mode == "partial" ? String(repeating:"长",count:1800) : ""),mine:true)
        let other = DreamEvidence(ref:DreamInputs.reference("notes","other"),source:"notes",date:now.addingTimeInterval(-90),
                                  title:"无关记录",text:"天气晴",mine:true)
        let page = [correction,other]
        var history = DreamHistory()
        history.seen[first] = history.stamp(for: prior)
        try history.save(app.home)
        let index = try DreamDeltaIndex.build(rows: page + (same ? [] : [prior]), deltas:page.map {
            .init(ref:$0.ref,source:$0.source,occurred:$0.date,discovered:now,changeKind:$0.ref == first ? .updated : .new,
                  isLate:false,signature:DreamStamp.signature($0),revision:history.stamp(for:$0).revision)
        },end:now,coverage:[])
        defer { index.cleanUp() }
        var pass = DreamPass(app,store,stage:.increment,start:start,end:now,replay:true,rows:page,history:history,
                             deltaIndex:index,allowed:{true})
        pass.inputs = DreamInputSnapshot(app,store)
        let corpus = pass.records.map { key,row in
            DreamRow(id:key,collection:"memory",label:row.title,body:row.body,source:"projects",citations:row.evidenceIDs,
                     version:row.id.uuidString+"."+AssistantEdits.revision(row),isOpen:true,evidenceCount:row.evidenceIDs.count,
                     projectBody:row.body,projectFields:row.fields)
        }
        let target = pass.records.first { $0.value.id == a.id }!.key
        let otherID = pass.records.first { $0.value.id == b.id }!.key
        var patch:Object = ["id":target,"evidence":[ref],"body":current,"fields":["2":"试点站点：11"]]
        switch mode {
        case "bodyOnly": patch["fields"] = nil
        case "fieldOnly": patch["body"] = nil
        case "append": patch["body"] = nil; patch["appendBody"] = current
        case "staleFront": patch["body"] = old + String(repeating:"历史。",count:100) + current
        case "wrongValue": patch["body"] = "本期 14"
        case "otherProject": patch["id"] = otherID
        default: break
        }
        var args: Object = ["summary":"核对本轮资料","edits":[Object](),"patches":[patch]]
        if ["noAction","sameRef","pending"].contains(mode) { args["patches"] = [Object]() }
        if mode == "pending" {
            args["correctionReview"] = [["id":target,"event":ref,"result":"pending","reason":"conflict"]]
        }
        var refs = mode == "unrelated" ? [other.ref] : [ref]
        if !same && mode != "noPrior" { refs.append(first) }
        let staged = try wire(index, corpus:corpus, refs:refs, cards:mode != "noCard", args:args)
        let accepted = ["pending","patch","samePatch"].contains(mode)
        try expect(staged == accepted,mode + " MCP")
        guard accepted || mode == "noAction" else { return }
        pass.answer = { _ in String(decoding: try JSONSerialization.data(withJSONObject:args),as:UTF8.self) }
        let draft = try await pass.prepare()
        let (after,receipt,_) = try pass.install(draft,all:page,unavailable:[],finalWindow:true)
        let reloaded = MemoryStore(folder:folder)
        let project = reloaded.allRecords.first { $0.id == a.id }
        try expect(reloaded.allRecords.first { $0.id == b.id }?.body == b.body &&
                   after.cursor == now && !after.isNew(correction) && !after.isNew(other),mode + " cursor/control")
        if mode == "patch" || mode == "samePatch" {
            try expect(project?.body == current && project?.fields["2"] == "试点站点：11" &&
                project?.evidenceIDs.contains(ref) == true && project?.evidenceIDs.contains(first) == true &&
                receipt.corrections?.contains { $0.result == .updated && $0.projectID == a.id } == true &&
                !after.hasPendingCorrection(for:a.id), mode + " readback")
        } else {
            try expect(after.hasPendingCorrection(for:a.id) && !after.hasPendingCorrection(for:b.id) &&
                project?.body == old && receipt.updated.isEmpty,mode + " pending")
        }
    }

    static func wire(_ index: DreamDeltaIndex, corpus: [DreamRow], refs: [String], cards: Bool, args: Object) throws -> Bool {
        let fm = FileManager.default, id = UUID()
        let folder = fm.temporaryDirectory.appendingPathComponent(OddotEdition.tempDirPrefix+"-Dream-"+id.uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        try fm.copyItem(at:index.file,to:folder.appendingPathComponent(DreamDeltaIndex.filename))
        try DreamHarness.data(corpus).write(to:folder.appendingPathComponent("corpus.json"))
        let contract = DreamCompletion.Contract(key:id.uuidString,attempt:1,kind:.organize,stage:.increment,deltaMode:true,
                                               deltaRefs:index.deltas.map(\.ref),deepSeekMode:OddotEdition.isDeepSeek)
        try JSONEncoder().encode(contract).write(to:folder.appendingPathComponent("contract.json"))
        let child = Process(), input = Pipe(), output = Pipe()
        child.executableURL = URL(fileURLWithPath:CommandLine.arguments[0])
        child.arguments = ["--dream-mcp",id.uuidString]
        child.standardInput = input
        child.standardOutput = output
        var bytes = Data()
        func call(_ name:String, _ params:Object) throws {
            let req:Object = ["id":bytes.count,"method":"tools/call","jsonrpc":"2.0","params":["name":name,"arguments":params] as Object]
            bytes.append(try JSONSerialization.data(withJSONObject:req))
            bytes.append(10)
        }
        try call("timeline_overview",["scope":"delta"])
        try call("evidence_get",["ids":refs])
        if cards { try call("memory_lookup",[:]) }
        try call("dream_complete",args)
        if OddotEdition.isDeepSeek { try call("dream_complete",args) }
        try child.run()
        try input.fileHandleForWriting.write(contentsOf:bytes)
        try input.fileHandleForWriting.close()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        try expect(child.terminationStatus == 0,"MCP exited")
        let staged = fm.fileExists(atPath: folder.appendingPathComponent("submitted.json").path)
        if !staged && args["correctionReview"] != nil { print(String(decoding:result.suffix(600),as:UTF8.self)) }
        return staged
    }

    static func restart(_ base: URL) async throws {
        let app = OddotStore(dataFolder:base.appendingPathComponent("desktop"))
        app.homeAccess = .full
        let store = MemoryStore(folder:base.appendingPathComponent("memory"))
        let day = Calendar.current.startOfDay(for:Date()).addingTimeInterval(-86400)
        let a = MemoryRecord(title:"澈岸传感",body:old,category:.projects,updated:day,state:1)
        try expect(store.commitConsolidation([a]),"restart seed")
        let item = Entry(user:true,text:raw,time:day.addingTimeInterval(1800))
        let other = Entry(user:true,text:"普通事件",time:day.addingTimeInterval(3600))
        app.desk.chats = [ChatLog(entries:[item,other])]
        var history = DreamHistory()
        history.deltaModeEnabled = true
        if OddotEdition.isDeepSeek {
            _ = try DeepSeekProviderStore.shared.save(DeepSeekPreset.chat.profile(), apiKey:"synthetic-corrections", activate:true)
            try DreamSetup.save(days:30, home:app.home, selected:[], account:app.dreamAccountStamp)
            try expect(app.dreamRouteAuthorized, "isolated synthetic route")
        }
        history.initialStart = day
        history.cursor = day
        history.nextDaily = day
        try history.save(app.home)
        var prompts = [String]()
        for hour in [2,4,6] {
            let now = day.addingTimeInterval(Double(hour*3600))
            let engine = DreamingEngine(clock:{now},sources:{[]},replay:true,sourceRoot:base,answer:{ prompt in
                prompts.append(prompt)
                return #"{"summary":"未作更正","edits":[]}"#
            })
            try await DreamRuntime(engine:engine).advance(to:now,app:app,library:store)
        }
        let loaded = try DreamHistory.read(app.home)
        try expect(prompts.count == 2 && prompts[1].contains("变化 1 条") && loaded.seen.count == 2 &&
                   loaded.pendingCorrections?.values.first?.attempts == 2 && loaded.correctionRefs(manual:false).isEmpty &&
                   !loaded.correctionRefs(manual:true).isEmpty, "restart bounded retry \(prompts.count)")
        let now = day.addingTimeInterval(8 * 3600)
        let corrected: Object = ["id":"m1", "body":current, "evidence":[DreamInputs.reference("oddot",item.id.uuidString)]]
        let engine = DreamingEngine(clock:{now},sources:{[]},replay:true,sourceRoot:base,answer:{ _ in
            let reply: Object = ["summary":"已核对补件","edits":[Object](),"patches":[corrected]]
            return String(decoding:try JSONSerialization.data(withJSONObject:reply),as:UTF8.self)
        })
        try await DreamRuntime(engine:engine).advance(to:now,app:app,library:store,manual:true)
        let resumed = try DreamHistory.read(app.home)
        try expect(resumed.pendingCorrections == nil && resumed.seen.count == 2 &&
                   store.allRecords.first(where: { $0.id == a.id })?.body == current, "manual verification clears only resolved correction")
    }
}
