import CryptoKit
import Foundation

struct DreamRow: Codable, Sendable {
    let id: String
    let collection: String
    let label: String
    let body: String
    var at: Date?
    var source: String?
    var ref: String?
    var mine: Bool?
    var citations:[String]? = nil
    var frozen:Bool? = nil
    var archivedInto:String? = nil
    var paired:Bool? = nil
    // Optional metadata for delta review. Never infer a version from a positional ID.
    var version: String? = nil
    var due: Date? = nil
    var isOpen: Bool? = nil
    var aliases: [String]? = nil
    var emptyBody: Bool? = nil
    var bodyLength: Int? = nil
    var evidenceCount: Int? = nil
    var linkCount: Int? = nil
}

struct DreamTrace: Codable, Sendable {
    var tools: [String] = []
    var tokensIn = 0
    var tokensOut = 0
    var retries = 0
    var task: String?
    var completion: String?
    var audit: DreamAudit?
    var elapsed: Double?
    var cachedTokens: Int?
    var effort: String?
    var providerOutcome: String?
    var receiptOutcome: String?
    mutating func add(_ other: Self) {
        addCosts(of:other)
        audit = other.audit ?? audit
        effort = other.effort ?? effort
        providerOutcome = other.providerOutcome ?? providerOutcome
        receiptOutcome = other.receiptOutcome ?? receiptOutcome
    }
    mutating func addCosts(of other:Self) {
        tools += other.tools
        tokensIn += other.tokensIn
        tokensOut += other.tokensOut
        retries += other.retries
        if let value = other.elapsed {elapsed = (elapsed ?? 0) + value}
        if let value = other.cachedTokens {cachedTokens = (cachedTokens ?? 0) + value}
    }
}

/// A per-inference, read-only corpus, limited to the horizon of this particular pass.
/// The MCP child cannot add a directory, request a SQL statement or advance the clock.
enum DreamHarness {
    typealias Object = [String: Any]
    struct Reply {
        let text: String
        var trace = DreamTrace()
    }

    static func data<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    static func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try data(value), as: UTF8.self)
    }
    private static func folder(_ id: UUID) -> URL {
        #if ODDOT_SANDBOX
        SandboxRuntime.scratchDirectory.appendingPathComponent(
            "\(OddotEdition.tempDirPrefix)-Dream-" + id.uuidString, isDirectory: true)
        #else
        FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(OddotEdition.tempDirPrefix)-Dream-" + id.uuidString, isDirectory: true)
        #endif
    }

    private static let stagedName = "staged-actions.json"

    // The host owns the pointer. The MCP child can only write in its private job directory.
    // A host crash leaves the last atomic snapshot there. On normal exit the host packs
    // that snapshot into the ticket's existing .progress file before removing the directory.
    private struct DeltaProgress: Codable {
        let context: String
        var directory: UUID?
        var snapshot: Data?

        func read() -> Data? {
            if let directory,
               let bytes = try? LocalConnector.read(folder(directory).appendingPathComponent(stagedName),
                                                     max: 16 * 1024 * 1024) { return bytes }
            return snapshot
        }
    }

    private static func resumeDelta(_ url: URL, id: UUID, contract: DreamCompletion.Contract,
                                    corpus: Data, index: DreamDeltaIndex) throws -> DeltaProgress {
        let context = DreamCompletion.digest(try data([
            contract.key, contract.stage?.rawValue ?? "", DreamCompletion.digest(corpus),
            index.digest,
            DreamCompletion.digest(try data((contract.deltaRefs ?? []).sorted()))
        ]))
        if let bytes = try? LocalConnector.read(url, max: 24 * 1024 * 1024),
           let prior = try? JSONDecoder().decode(DeltaProgress.self, from: bytes), prior.context == context,
           let staged = prior.read() {
            try staged.write(to: folder(id).appendingPathComponent(stagedName), options: .atomic)
        }
        let marker = DeltaProgress(context: context, directory: id)
        try data(marker).write(to: url, options: .atomic)
        return marker
    }

    private static func references(_ exposed: [String: String], sources: [String: String], read: Set<String>) -> [DreamRow] {
        exposed.compactMap { key, ref in
            read.contains(ref)
                ? DreamRow(id: key, collection: "event", label: "", body: "", source: sources[key] ?? sources[ref], ref: ref)
                : nil
        }
    }

    @MainActor private static func saveActions(_ changes: DreamActions, contract: DreamCompletion.Contract,
                                              audit: DreamAudit, exposed: [String: String], to url: URL) throws {
        var copy = changes
        var state = try copy.call("dream_changes", args: [:], contract: contract, corpus: [])
        var compact = audit
        compact.steps = nil
        let read = Set(compact.readEvents)
        state["audit"] = try JSONSerialization.jsonObject(with: data(compact))
        state["exposed"] = exposed.filter { read.contains($0.value) }
        state["key"] = contract.key
        let bytes = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
        guard bytes.count <= 16 * 1024 * 1024 else { throw DreamInspector.Rejection("Stage too large. Submit or discard pending changes.") }
        try bytes.write(to: url, options: .atomic)
    }

    @MainActor private static func restoreActions(_ url: URL, contract: DreamCompletion.Contract, corpus: [DreamRow],
                                                 changes: inout DreamActions, inspector: inout DreamInspector,
                                                 exposed: inout [String: String]) throws {
        let bytes = try LocalConnector.read(url, max: 16 * 1024 * 1024)
        guard let state = try JSONSerialization.jsonObject(with: bytes) as? Object,
              state["key"] as? String == contract.key, let audit = state["audit"] as? Object,
              let ids = state["exposed"] as? [String: String], let pending = state["pending"] as? [Object]
        else { throw DreamCompletion.Problem.invalid_receipt }
        let log = try JSONDecoder().decode(DreamAudit.self, from: JSONSerialization.data(withJSONObject: audit))
        let snapshot = corpus + references(ids, sources: [:], read: Set(log.readEvents))
        for item in pending {
            guard let name = item["tool"] as? String, OddotMCP.writes.contains(name),
                  let args = item["arguments"] as? Object else { throw DreamCompletion.Problem.invalid_receipt }
            _ = try changes.call(name, args: args, contract: contract, corpus: snapshot)
        }
        inspector.restore(log)
        exposed = ids
    }

    @MainActor static func runIfRequested() {
        guard CommandLine.arguments.dropFirst().first == "--dream-mcp" else { return }
        guard CommandLine.arguments.count == 3, let id = UUID(uuidString: CommandLine.arguments[2]) else { exit(64) }
        let path = folder(id)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path.path),
            attributes[.type] as? FileAttributeType == .typeDirectory,
            (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
            (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
            let file = try? LocalConnector.read(path.appendingPathComponent("corpus.json"), max: 128 * 1024 * 1024)
        else { exit(66) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var corpus = try? decoder.decode([DreamRow].self, from: file) else { exit(65) }
        let contract = (try? Data(contentsOf: path.appendingPathComponent("contract.json"))).flatMap {
            try? JSONDecoder().decode(DreamCompletion.Contract.self, from: $0)
        }
        if contract?.deepSeekMode == true {
            setenv("ODDOT_DREAM_PROVIDER", "claude-deepseek", 1)
        }
        var plan=contract?.plan
        let indexed = contract?.indexed == true
        let delta = contract?.deltaMode == true
        let started = ContinuousClock.now
        func deadlineNotice() -> String? {
            guard delta, let seconds = contract?.softDeadlineSeconds, seconds >= 0,
                  started.duration(to: .now) >= .seconds(seconds) else { return nil }
            return "已达到软截止时间（\(seconds / 60) 分钟），请尽快完成当前核对、整理重复与合并，并调用 dream_complete 提交本轮结果。"
        }
        if delta {
            guard !indexed, plan == nil, contract?.kind == .organize, contract?.stage != nil else { exit(65) }
            // Only evidence read from the delta index may authorize a mutation.
            corpus.removeAll { $0.collection == "event" }
        }
        let revising = contract?.inherited != nil
        var exposed = contract?.inherited ?? [:]
        var exposedSources = [String: String]()
        exposed.merge(contract?.previousIDs ?? [:]){_,b in b}
        var staging: FirstDreamStaging?
        if indexed {
            guard let loaded=try? FirstDreamStaging(folder:path,contract:contract) else{exit(65)}
            staging=loaded
        }
        var availableTools = (contract?.kind == .report && corpus.isEmpty) ? [] : definitions(stage:contract?.stage,corpus:corpus)
        if delta {
            availableTools.removeAll { DreamDeltaReader.toolNames.contains($0["name"] as? String ?? "") }
            availableTools += DreamDeltaReader.tools()
        }
        if indexed {
            availableTools.removeAll { $0["name"] as? String == "timeline_search" }
            availableTools += FirstDreamReader.tools(revising:revising) + FirstDreamStaging.tools
        }
        if let plan {
            availableTools.removeAll {["draft_save","draft_list","timeline_context","draft_read","evidence_get"].contains($0["name"] as? String ?? "")}
            availableTools.append(FirstDreamReviewPlan.reviewTool)
            availableTools.append(plan.review ? FirstDreamReviewPlan.decideTool : FirstDreamReviewPlan.saveTool)
            let str:Object=["type":"string"]
            let fields:Object=["id":str,"ids":["type":"array","items":str,"minItems":1] as Object,"limit":["type":"integer","minimum":1] as Object,"offset":["type":"integer","minimum":0] as Object,
                "text_offset":["type":"integer","minimum":0],"radius":["type":"integer","minimum":1,"maximum":12],
                "scope":["type":"string","enum":["topic","all"]] as Object]
            availableTools.append(["name":"evidence_get",
                "annotations":["readOnlyHint":true,"destructiveHint":false,"openWorldHint":false],
                "description":"Read one event by id or a list of ids. For next_offset repeat the ids with offset. For neighbors use id + radius and optional scope=all. For long text continue with id + text_offset.",
                "inputSchema":["type":"object","properties":fields,"additionalProperties":false] as Object])
            if revising,let file=try? LocalConnector.read(path.appendingPathComponent("draft.json"),max:1_048_576),file.count>80_000 {
                availableTools+=FirstDreamReader.tools(revising:true).filter{$0["name"] as? String=="draft_read"}
            }
        }
        var changes=DreamActions()
        if let contract { availableTools += OddotMCP.actions(contract,corpus:corpus) }
        let capabilities=Set(availableTools.compactMap{$0["name"] as? String})
        let decisionFile=path.appendingPathComponent("decisions.json")
        var decisions=FirstDreamDecisions()
        if plan?.review==true,FileManager.default.fileExists(atPath:decisionFile.path) {
            guard let bytes=try? LocalConnector.read(decisionFile,max:1_048_576),
                  let stored=try? JSONSerialization.jsonObject(with:bytes) as? [String:Object] else{exit(65)}
            decisions.rows=stored
        }
        let required=Set(plan?.review==true ? plan!.written:[])
        var inspector = DreamInspector(stage: contract?.stage, corpus: corpus, reviewIDs: required,
            deltaMode: delta, deltaRefs: Set(contract?.deltaRefs ?? []),
            verifiedCardVersions: contract?.verifiedCardVersions ?? [:])
        let stagedURL = path.appendingPathComponent(stagedName)
        var nudgedCoverage = false
        var nudgedMoments = false
        var nudgedExtraction = false
        if delta, let contract {
            exposed = [:]
            if FileManager.default.fileExists(atPath: stagedURL.path) {
                do {
                    try restoreActions(stagedURL, contract: contract, corpus: corpus,
                                       changes: &changes, inspector: &inspector, exposed: &exposed)
                } catch { exit(65) }
            }
        } else if let prior=contract?.prior {inspector.restore(prior)}
        while let line = readLine() {
            autoreleasepool {
                let requestBytes=Data(line.utf8)
                let request=try? JSONSerialization.jsonObject(with:requestBytes) as? Object
                if requestBytes.count>=524288 || request==nil {
                    let detail = request==nil ? "Invalid JSON." : "Request exceeds 512 KiB. Split the batch into smaller calls."
                    let message:Object=["jsonrpc":"2.0","id":request?["id"] ?? NSNull(),
                        "error":["code":request==nil ? -32700:-32602,"message":detail] as Object]
                    if var data=try? JSONSerialization.data(withJSONObject:message) {
                        data.append(10)
                        try? FileHandle.standardOutput.write(contentsOf:data)
                    }
                    return
                }
                guard let request,let key=request["id"],let method=request["method"] as? String else{return}
                let p = request["params"] as? Object ?? [:]
                var reply: Object = ["id": key, "jsonrpc": "2.0"]
                switch method {
                case "initialize":
                    let version = p["protocolVersion"] as? String ?? ""
                    reply["result"] =
                        [
                            "protocolVersion": ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"].contains(
                                version) ? version : "2025-11-25",
                            "capabilities": ["tools": ["listChanged": false]],
                            "serverInfo": ["name": OddotEdition.mcpDreamServerName, "version": "1.0"],
                        ] as Object
                case "ping": reply["result"] = Object()
                case "tools/list":
                    reply["result"] = [
                        "tools": OddotMCP.publish(availableTools + (contract.map { [DreamCompletion.definition($0)] } ?? []))
                    ]
                case "tools/call":
                    do {
                        var value: Object
                        let name=p["name"] as? String ?? ""
                        let directSave=name=="memory_create" && plan?.review==false
                        if (OddotMCP.writes.contains(name) || name=="dream_changes") && !directSave {
                            guard let contract,capabilities.contains(name),let args=p["arguments"] as? Object else {
                                throw DreamInspector.Rejection("Tool unavailable in this stage. Check tools/list.")
                            }
                            var snapshot=corpus
                            if indexed || delta {
                                var read = Set(inspector.receipt.readEvents)
                                if indexed { read.formUnion(contract.inherited?.values.map { $0 } ?? []) }
                                snapshot += references(exposed, sources: exposedSources, read: read)
                            }
                            guard !FileManager.default.fileExists(atPath:path.appendingPathComponent("submitted.json").path) else {
                                throw DreamInspector.Rejection("This turn was already submitted. No further changes are accepted.")
                            }
                            var next = changes
                            value = try next.call(name, args: args, contract: contract, corpus: snapshot)
                            if delta && (name != "dream_changes" || !args.isEmpty) {
                                try saveActions(next, contract: contract, audit: inspector.receipt, exposed: exposed, to: stagedURL)
                            }
                            changes = next
                            if delta && DeepSeekHarness.isActive && (value["needs_fix"] as? Int ?? 0) == 0 && deadlineNotice() == nil {
                                let indexFile = path.resolvingSymlinksInPath().appendingPathComponent(DreamDeltaIndex.filename)
                                if let stats = try? DreamDeltaReader.unreadHighSignalDeltas(
                                    file: indexFile, readRefs: Set(inspector.receipt.readEvents)),
                                   stats.totalHighSignal > 0
                                {
                                    let untouched = stats.totalBySource.filter { src, total in
                                        total > 0 && (stats.unreadBySource[src] ?? 0) == total
                                    }.keys.sorted()
                                    let readRatio = Double(stats.totalHighSignal - stats.totalUnread) / Double(stats.totalHighSignal)
                                    let ctxCalls = inspector.receipt.calls["timeline_context"] ?? 0
                                    let evCalls = inspector.receipt.calls["evidence_get"] ?? 0
                                    if !untouched.isEmpty || (stats.totalHighSignal <= 2000 && readRatio < 0.96) {
                                        let remaining = (try? DreamHarness.json(stats.unreadBySource)) ?? "{}"
                                        value["coverage_warning"] = "尚有未读高信号增量 \(stats.totalUnread)/\(stats.totalHighSignal)（\(remaining)）。提交 dream_complete 前请按 source 并发分页扫完（limit=48, offset=0,48,96... 直到 next_offset 耗尽，切勿只按零散 topic 抽查）。"
                                    }
                                    if stats.totalHighSignal <= 250 && (ctxCalls < 4 || evCalls == 0) {
                                        value["context_warning"] = "当前小窗口（ctxCalls=\(ctxCalls), evGetCalls=\(evCalls), totalRead=\(inspector.receipt.readEvents.count)）。提交 dream_complete 前请对 active_conversations 中 pre_window_count>0 的核心会话并发调用 timeline_context(id=sample_id, scope=\"topic\", radius=12)，并对 historical_citation_batches 中全部批次并发调用 evidence_get(ids=batch, limit=48)。"
                                    }
                                    let reqMemCount = inspector.required.filter { $0.hasPrefix("m") }.count
                                    if stats.totalHighSignal >= 400 && changes.stagedMemoryUpdateCount < 8 {
                                        value["update_coverage_hint"] = "本大窗口含 \(stats.totalHighSignal) 条高信号事件，当前仅暂存 \(changes.stagedMemoryUpdateCount) 条 memory_update。请对照 memory_catalog 逐一核查重要主线（项目/科研/任务/人际/规则），凡值得记入 moments 的进展必须同步更新对应既有主卡（更新时务必刷新 body 摘要，不要只改 fields）。"
                                    } else if reqMemCount >= 12 && changes.stagedMemoryUpdateCount < 6 {
                                        value["update_coverage_hint"] = "本窗口有 \(reqMemCount) 张必看活跃卡（required_memory_ids），请顺带复核其中临近/已过截止日期的任务与活跃项目，凡状态、进度或时间线发生变化请同步 memory_update 刷新 body 与字段。"
                                    }
                                    value["moments_reminder"] = "提交 dream_complete 时务必附上 2–4 条精炼准确的 moments（含已读 evidence），不要留空数组 []。"
                                }
                            }
                        } else if let active=plan,name=="memory_decide",active.review {
                            guard let action=p["arguments"] as? Object,let entries=action["decisions"] as? [Object] else{
                                throw DreamInspector.Rejection("Use decisions with left, right, action and reason. Include body for merge.")
                            }
                            value=try decisions.save(entries,plan:active,inspector:inspector,corpus:corpus,file:decisionFile)
                            try data(inspector.receipt).write(to:path.appendingPathComponent("audit.json"),options:.atomic)
                        } else if let active=plan,name=="memory_review" {
                            value=try active.page(p["arguments"] as? Object ?? [:],corpus:corpus,decisions:decisions)
                            inspector.observe(name,args:p["arguments"] as? Object ?? [:],result:value)
                            try data(inspector.receipt).write(to:path.appendingPathComponent("audit.json"),options:.atomic)
                        } else if let active=plan,!active.review,(name=="memory_save" || directSave) {
                            var input=p["arguments"] as? Object ?? [:]
                            if directSave {input=["items":[input]]}
                            guard let raw=input["items"] as? [Any],!raw.isEmpty else{
                                throw DreamInspector.Rejection("items: send an array of {category,title,body,evidence}.")
                            }
                            try data(inspector.receipt).write(to:path.appendingPathComponent("audit.json"),options:.atomic)
                            let items=raw.map{$0 as? Object ?? [:]}
                            let token=UUID().uuidString
                            let request:Object=["id":token,"items":items,"next":input["next"] as? String ?? ""]
                            let target=path.appendingPathComponent("batch-request.json")
                            let replyFile=path.appendingPathComponent(token+".reply")
                            defer{try? FileManager.default.removeItem(at:replyFile)}
                            guard !FileManager.default.fileExists(atPath:target.path) else{throw DreamInspector.Rejection("A batch is still being saved. Check memory_review before retrying.")}
                            try JSONSerialization.data(withJSONObject:request).write(to:target,options:.atomic)
                            let deadline=Date().addingTimeInterval(75)
                            while !FileManager.default.fileExists(atPath:replyFile.path) && Date()<deadline {
                                Thread.sleep(forTimeInterval:0.04)
                            }
                            guard let bytes=try? LocalConnector.read(replyFile,max:8*1024*1024),
                                  var result=try JSONSerialization.jsonObject(with:bytes) as? Object else {
                                throw DreamInspector.Rejection("No acknowledgment. Retry the same batch; identical writes are idempotent.")
                            }
                            if let issue=result["error"] as? String {throw DreamInspector.Rejection(issue)}
                            if let raw=result.removeValue(forKey:"rows") {
                                let rows=try decoder.decode([DreamRow].self,from:JSONSerialization.data(withJSONObject:raw))
                                for row in rows {
                                    corpus.removeAll{$0.id==row.id}
                                    corpus.append(row)
                                    if plan?.written.contains(row.id)==false {plan?.written.append(row.id)}
                                }
                            }
                            plan?.batches=result["batches"] as? Int ?? active.batches
                            if let note=input["next"] as? String,!note.isEmpty,(result["saved"] as? Int ?? 0)>0 {
                                plan?.next=Array((active.next+[String(note.prefix(300))]).suffix(5))
                            }
                            value=result
                        } else if indexed && plan==nil && name=="draft_list" {
                            value=try staging!.list(p["arguments"] as? Object ?? [:])
                        } else if indexed && plan==nil && name=="draft_save" {
                            let refs=Set(inspector.receipt.readEvents).union(contract?.inherited?.values.map{$0} ?? [])
                            let keys=refs.union(exposed.compactMap{refs.contains($0.value) ? $0.key:nil})
                            value=try staging!.accept(p["arguments"] as? Object ?? [:],allowed:keys,final:false)
                        } else if let contract, name == DreamCompletion.name {
                            var submission=p
                            if OddotMCP.supported(contract),let input=p["arguments"] as? Object {
                                // Report indices in the caller's own list, before appending staged changes.
                                if !indexed && !delta {try OddotMCP.explainInvalidFields(input,stage:contract.stage,corpus:corpus)}
                                submission["arguments"]=try changes.combine(input)
                            }
                            if indexed {
                                let refs=Set(inspector.receipt.readEvents).union(contract.inherited?.values.map{$0} ?? [])
                                let keys=refs.union(exposed.compactMap{refs.contains($0.value) ? $0.key:nil})
                                var args=submission["arguments"] as? Object ?? [:]
                                if plan != nil && args["edits"]==nil {args["edits"]=[] as [Object]}
                                if let plan {
                                    guard let summary=args["summary"] as? String, !summary.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                                          summary.count<=5000 else{throw DreamInspector.Rejection("summary: give a short handoff (1–5000 characters).")}
                                    if args["merges"] != nil || args["identityReview"] != nil || args["deletions"] != nil {
                                        throw DreamInspector.Rejection("Use memory_decide during review. No raw merge or deletion commands.")
                                    }
                                    if plan.review {
                                        if let raw=args.removeValue(forKey:"decisions") {
                                            guard let actions=raw as? [Object] else {throw DreamInspector.Rejection("decisions must be a list.")}
                                            if !actions.isEmpty {
                                                let result=try decisions.save(actions,plan:plan,inspector:inspector,corpus:corpus,file:decisionFile)
                                                if let error=(result["results"] as? [Object])?.first(where:{$0["error"] != nil}) {
                                                    throw DreamInspector.Rejection("Other decisions saved. Fix entry \(error["index"] ?? "") via memory_decide. \(error["error"] ?? "")")
                                                }
                                            }
                                        }
                                        args["decisions"]=decisions.list
                                    } else if args["decisions"] != nil {throw DreamInspector.Rejection("Use decisions during review only.")}
                                }
                                args=try staging!.accept(args,allowed:keys,final:true)
                                if let plan {args=try plan.resolve(args,inspected:inspector.inspected,corpus:corpus)}
                                submission["arguments"]=args
                            }
                            if contract.stage != nil {
                                let reviewingSaved=plan?.review==true && !(plan?.written.isEmpty ?? true) && !inspector.inspected.isEmpty
                                if indexed && inspector.receipt.readEvents.isEmpty && !reviewingSaved {
                                    throw DreamInspector.Rejection("Verify timeline evidence with timeline_search or evidence_get before submitting.")
                                }
                                if let args=submission["arguments"] as? Object,plan != nil {
                                    for (i,item) in (args["moments"] as? [Object] ?? []).enumerated() {
                                        guard let title=item["title"] as? String,!title.isEmpty,
                                              let refs=item["evidence"] as? [String],!refs.isEmpty else{
                                            throw DreamInspector.Rejection("moments[\(i)] needs a title and verified evidence IDs.")
                                        }
                                    }
                                }
                                if var args = submission["arguments"] as? Object {
                                    let corpusByID = Dictionary(uniqueKeysWithValues: corpus.map { ($0.id, $0) })
                                    if DeepSeekHarness.isActive {
                                        // Normalize safe schema edge cases & auto-resolve mechanical conflicts so DreamCompletion.validate never throws opaque invalid_receipt.
                                        var droppedPatchIDs = Set<String>()
                                        if var rawMerges = args["merges"] as? [Object] {
                                            for i in rawMerges.indices {
                                                if let single = rawMerges[i]["from"] as? String {
                                                    rawMerges[i]["from"] = [single]
                                                }
                                                if let body = rawMerges[i]["body"] as? String {
                                                    rawMerges[i]["body"] = OddotMCP.sanitizeInternalIDs(body)
                                                }
                                                if let keepID = rawMerges[i]["keep"] as? String,
                                                   let fromIDs = rawMerges[i]["from"] as? [String],
                                                   fromIDs.count == 1, let fromID = fromIDs.first,
                                                   let keepRow = corpusByID[keepID], let fromRow = corpusByID[fromID]
                                                {
                                                    let needPairedSwap = fromRow.paired == true && keepRow.paired != true
                                                    let needReverseSwap = keepRow.emptyBody == true && fromRow.emptyBody != true
                                                        && keepRow.label.count > 35 && fromRow.label.count < keepRow.label.count
                                                    if needPairedSwap || needReverseSwap {
                                                        rawMerges[i]["keep"] = fromID
                                                        rawMerges[i]["from"] = [keepID]
                                                    }
                                                }
                                                for fid in (rawMerges[i]["from"] as? [String] ?? []) {
                                                    droppedPatchIDs.insert(fid)
                                                }
                                            }
                                            args["merges"] = rawMerges
                                        }
                                        if let dels = args["deletions"] as? [Object] {
                                            for item in dels {
                                                if let did = item["id"] as? String { droppedPatchIDs.insert(did) }
                                            }
                                        }
                                        if !droppedPatchIDs.isEmpty, let patches = args["patches"] as? [Object] {
                                            args["patches"] = patches.filter { p in
                                                guard let pid = p["id"] as? String else { return true }
                                                return !droppedPatchIDs.contains(pid)
                                            }
                                        }
                                        if let rawPlans = args["todoPlan"] as? [Object] {
                                            let validTodoIDs = Set(corpus.filter { $0.collection == "todo" }.map(\.id))
                                            var seen = Set<String>()
                                            var cleaned = [Object]()
                                            for item in rawPlans.reversed() {
                                                guard let tid = item["id"] as? String, validTodoIDs.contains(tid), seen.insert(tid).inserted else { continue }
                                                var copy = item
                                                if let act = copy["action"] as? String, act.count > 200 {
                                                    copy["action"] = String(act.prefix(200))
                                                }
                                                if let same = copy["sameAs"] as? String, !same.isEmpty && (same == tid || !validTodoIDs.contains(same)) {
                                                    copy["sameAs"] = nil
                                                }
                                                cleaned.append(copy)
                                            }
                                            args["todoPlan"] = Array(cleaned.reversed())
                                        }
                                        if var rawReviews = args["identityReview"] as? [Object] {
                                            for i in rawReviews.indices {
                                                if let why = rawReviews[i]["reason"] as? String, why.count > 380 {
                                                    rawReviews[i]["reason"] = String(why.prefix(380))
                                                }
                                            }
                                            args["identityReview"] = rawReviews
                                        }
                                        if let rawMoments = args["moments"] as? [Object] {
                                            let readSet = Set(inspector.receipt.readEvents)
                                            let knownEv = readSet.union(exposed.compactMap { readSet.contains($0.value) ? $0.key : nil })
                                            var validMoments = [Object]()
                                            for m in rawMoments {
                                                guard let title = m["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                                      let ev = m["evidence"] as? [String] else { continue }
                                                let verified = ev.filter { knownEv.contains($0) }
                                                guard !verified.isEmpty else { continue }
                                                var copy = m
                                                copy["evidence"] = verified
                                                validMoments.append(copy)
                                            }
                                            args["moments"] = validMoments
                                        }
                                        submission["arguments"] = args
                                    }
                                    if let merges = args["merges"] as? [Object] {
                                        for (i, item) in merges.enumerated() {
                                            if let body = item["body"] as? String {
                                                try OddotMCP.checkCleanProse(body, field: "merges[\(i)].body")
                                            }
                                            if DeepSeekHarness.isActive,
                                               let keepID = item["keep"] as? String,
                                               let keepRow = corpusByID[keepID]
                                            {
                                                let fromIDs = (item["from"] as? [String]) ?? (item["from"] as? String).map { [$0] } ?? []
                                                for fromID in fromIDs {
                                                    guard let fromRow = corpusByID[fromID] else { continue }
                                                    if fromRow.frozen != keepRow.frozen {
                                                        throw DreamInspector.Rejection("merges[\(i)]: Do not mix frozen and active cards (\(fromID)/\(keepID)). Merge active+active or frozen+frozen only.")
                                                    }
                                                    if fromRow.source == "tasks" && keepRow.source == "tasks"
                                                        && fromRow.isOpen == false && keepRow.isOpen != false
                                                    {
                                                        throw DreamInspector.Rejection("merges[\(i)]: Do not merge completed historical task \(fromID) into open task \(keepID). Keep historical closed tasks separate.")
                                                    }
                                                    if fromRow.source == "people" && keepRow.source == "people" {
                                                        let combined = keepRow.body + " " + fromRow.body
                                                        if combined.contains("未核实") || combined.contains("存疑") || combined.contains("待本人确认") {
                                                            throw DreamInspector.Rejection("merges[\(i)]: Unverified person identity between \(fromID) (\(fromRow.label)) and \(keepID) (\(keepRow.label)). Never merge people cards while real-name correspondence is unverified.")
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                if delta && DeepSeekHarness.isActive && !nudgedCoverage && deadlineNotice() == nil {
                                    let indexFile = path.resolvingSymlinksInPath().appendingPathComponent(DreamDeltaIndex.filename)
                                    if let stats = try? DreamDeltaReader.unreadHighSignalDeltas(
                                        file: indexFile, readRefs: Set(inspector.receipt.readEvents)),
                                       stats.totalHighSignal > 0
                                    {
                                        let untouched = stats.totalBySource.filter { src, total in
                                            total > 0 && (stats.unreadBySource[src] ?? 0) == total
                                        }.keys.sorted()
                                        let readRatio = Double(stats.totalHighSignal - stats.totalUnread) / Double(stats.totalHighSignal)
                                        let ctxCalls = inspector.receipt.calls["timeline_context"] ?? 0
                                        let evCalls = inspector.receipt.calls["evidence_get"] ?? 0
                                        let needsContext = stats.totalHighSignal <= 250 && (ctxCalls < 3 || evCalls == 0)
                                        if !untouched.isEmpty || (stats.totalHighSignal <= 2000 && readRatio < 0.94) || needsContext {
                                            nudgedCoverage = true
                                            let remaining = try DreamHarness.json(stats.unreadBySource)
                                            var hint = "coverage_incomplete: High-signal coverage needs one more pass (\(stats.totalHighSignal - stats.totalUnread)/\(stats.totalHighSignal) deltas read, totalRead=\(inspector.receipt.readEvents.count), ctxCalls=\(ctxCalls), evGetCalls=\(evCalls), unread=\(remaining)). "
                                            if !untouched.isEmpty || (stats.totalHighSignal <= 2000 && readRatio < 0.94) {
                                                hint += "Finish parallel timeline_search(scope=\"delta\", source=..., limit=48, offset=...) on unread sources until next_offset is exhausted. "
                                            }
                                            if needsContext {
                                                hint += "Also expand pre-window history: call parallel timeline_context(id=sample_id, scope=\"topic\", radius=12) on active_conversations with pre_window_count>0 AND parallel evidence_get(ids=batch, limit=48) on historical_citation_batches, then call dream_complete."
                                            }
                                            throw DreamInspector.Rejection(hint)
                                        }
                                    }
                                }
                                if delta && DeepSeekHarness.isActive && !nudgedExtraction && deadlineNotice() == nil,
                                   inspector.receipt.readEvents.count >= 400 && changes.stagedMemoryMutationCount <= 4
                                {
                                    nudgedExtraction = true
                                    let momentsCount = ((submission["arguments"] as? Object)?["moments"] as? [Object])?.count ?? 0
                                    throw DreamInspector.Rejection(
                                        "extraction_thin: You read \(inspector.receipt.readEvents.count) events and logged \(momentsCount) moments, but only staged \(changes.stagedMemoryMutationCount) memory updates/creates. Re-check every substantive work/research/task/relationship thread in your moments against memory_catalog: call dream_changes to update matching existing cards, and if a substantive active project/research thread has no card in memory_catalog yet (due to time cutoff), create a concise card so it is not lost in moments alone, then resubmit dream_complete."
                                    )
                                }
                                if delta && DeepSeekHarness.isActive && !nudgedMoments && deadlineNotice() == nil,
                                   inspector.receipt.readEvents.count >= 25 && changes.stagedMemoryMutationCount >= 2,
                                   ((submission["arguments"] as? Object)?["moments"] as? [Object] ?? []).isEmpty
                                {
                                    nudgedMoments = true
                                    throw DreamInspector.Rejection(
                                        "moments: This window staged \(changes.stagedMemoryMutationCount) memory changes across \(inspector.receipt.readEvents.count) read events, but moments is empty. Include 2–4 concise factual moments (with verified evidence IDs) capturing the latest state changes so downstream Daily Review stays accurate."
                                    )
                                }
                                try inspector.validate(submission["arguments"] as? Object ?? [:],corpus:corpus)
                                try data(inspector.receipt).write(to:path.appendingPathComponent("audit.json"),options:.atomic)
                            }
                            if contract.kind == .report && DeepSeekHarness.isActive,
                               let args = submission["arguments"] as? Object,
                               let body = args["body"] as? String
                            {
                                let count = body.trimmingCharacters(in: .whitespacesAndNewlines).count
                                if count > 540 {
                                    throw DreamInspector.Rejection(
                                        "body: 复盘当前 \(count) 字，超出 380–540 字上限。请压缩次要时间戳、重复背景与括号细枝末节，精简至 420–525 字内（保留开头一句、2–3 个叙事主题小标题及核心事实与待核项）后重新提交。"
                                    )
                                }
                            }
                            var fetched = Set(inspector.receipt.readEvents)
                            if !delta { fetched.formUnion(contract.inherited?.values.map { $0 } ?? []) }
                            value = try DreamCompletion.submit(submission, to: path, contract: contract,
                                corpus: corpus + references(exposed, sources: exposedSources, read: fetched))
                        } else {
                            let args = (p["arguments"] as? Object ?? [:]).filter { !($0.value is NSNull) }
                            let method = name=="evidence_get" && indexed && (args["radius"] != nil || args["scope"] != nil) ? "timeline_context":name
                            if delta && DreamDeltaReader.toolNames.contains(method) {
                                let file = path.resolvingSymlinksInPath().appendingPathComponent(DreamDeltaIndex.filename)
                                value = try DreamDeltaReader.query(file: file, method: method, args: args)
                                if method == "timeline_overview" {
                                    let allMems = corpus.filter { $0.collection == "memory" }
                                    let memOffsets = stride(from: 0, to: allMems.count, by: 48).map { $0 }
                                    value["memory_total"] = allMems.count
                                    value["memory_page_offsets"] = memOffsets
                                    let missing = inspector.required.subtracting(inspector.inspected).sorted()
                                    if !missing.isEmpty {
                                        let memIDs = missing.filter { $0.hasPrefix("m") }
                                        let todoIDs = missing.filter { $0.hasPrefix("t") }
                                        value["required_cards"] = missing
                                        if !memIDs.isEmpty { value["required_memory_ids"] = memIDs }
                                        if !todoIDs.isEmpty { value["required_todo_ids"] = todoIDs }
                                        value["required_cards_hint"] = "先用 1 轮并发 memory_lookup(offset=..., limit=48)（覆盖 memory_page_offsets 全部页）与 todo_lookup(limit=48) 通览全库一次，可同时覆盖 100% 必看卡与既有主卡且不重读；之后仅用 memory_catalog 定位 ID，切勿重复全库重读。"
                                    }
                                    if DeepSeekHarness.isActive {
                                        let catalog: [String] = allMems.compactMap { row in
                                            guard row.frozen != true else { return nil }
                                            let cat = row.source ?? ""
                                            let open = row.isOpen == false ? "closed" : "open"
                                            return "\(row.id)|\(cat)|\(open)|\(String(row.label.prefix(48)))"
                                        }
                                        if !catalog.isEmpty {
                                            value["memory_catalog"] = catalog
                                            value["memory_catalog_hint"] = "全库活跃记忆卡目录（id|类别|状态|标题）。准备新建卡前先核对目录，凡已有主卡覆盖的主题请直接更新原卡，严禁重复建卡。"
                                        }
                                    }
                                    if let stats = try? DreamDeltaReader.unreadHighSignalDeltas(
                                        file: file, readRefs: Set(inspector.receipt.readEvents)),
                                       stats.totalHighSignal > 0
                                    {
                                        value["unread_high_signal_by_source"] = stats.unreadBySource
                                        value["unread_high_signal_total"] = stats.totalUnread
                                        value["coverage_hint"] = "按 Wave 1（feishu/github/notion/calendar/just-press-record 等小体量高信号源 -> 立即 dream_changes 暂存）与 Wave 2（按 large_source_page_offsets 逐页并发全扫大源、绝不跳页 + active_conversations 的 timeline_context + historical_citation_batches 批量 evidence_get）分波推进。"
                                        if DeepSeekHarness.isActive {
                                            var largeOffsets = [String: [Int]]()
                                            for (src, cnt) in stats.unreadBySource where cnt > 96 {
                                                largeOffsets[src] = stride(from: 0, to: cnt, by: 48).map { $0 }
                                            }
                                            if !largeOffsets.isEmpty {
                                                value["large_source_page_offsets"] = largeOffsets
                                            }
                                            let readSet = Set(inspector.receipt.readEvents)
                                            var candRefs = [String]()
                                            let reqMems = allMems.filter { inspector.required.contains($0.id) }
                                            let openMems = allMems.filter { !inspector.required.contains($0.id) && $0.frozen != true && $0.isOpen != false }
                                            for row in reqMems + openMems {
                                                for ref in row.citations ?? [] where !readSet.contains(ref) {
                                                    candRefs.append(ref)
                                                }
                                            }
                                            let refLimit = stats.totalHighSignal <= 250 ? 144 : 96
                                            if let validRefs = try? DreamDeltaReader.existingRefs(file: file, refs: candRefs, limit: refLimit),
                                               !validRefs.isEmpty
                                            {
                                                var batches = [[String]]()
                                                var idx = 0
                                                while idx < validRefs.count {
                                                    batches.append(Array(validRefs[idx..<min(idx + 48, validRefs.count)]))
                                                    idx += 48
                                                }
                                                value["historical_citation_batches"] = batches
                                                value["historical_citation_ids"] = batches.first ?? []
                                                value["small_window_history_hint"] = "请同步核查历史脉络：① 对 active_conversations 中 pre_window_count>0 的核心会话并发调用 timeline_context(id=sample_id, scope=\"topic\", radius=12)；② 对 historical_citation_batches 中的全部批次并发调用 evidence_get(ids=batch, limit=48) 复核活跃/必看卡的历史引证。"
                                            }
                                        }
                                    }
                                    if DeepSeekHarness.isActive,
                                       let convs = try? DreamDeltaReader.activeDeltaConversations(file: file, limit: 12),
                                       !convs.isEmpty
                                    {
                                        value["active_conversations"] = convs
                                    }
                                    // Surface ONLY truly tiny, non-empty, low-evidence, absorbed state=4 stubs (never empty unlinked frozen snapshots or milestones/reports).
                                    let retireRows = corpus.filter { row in
                                        guard row.collection == "memory", row.source == "tasks",
                                              row.isOpen == false, row.paired != true,
                                              !row.body.contains("pinned")
                                        else { return false }
                                        let bLen = row.bodyLength ?? 999
                                        let evCnt = row.evidenceCount ?? 99
                                        let lnkCnt = row.linkCount ?? 0
                                        guard bLen >= 1 && lnkCnt >= 1 else { return false }
                                        let isTinyAbsorbed = bLen <= 45 && evCnt <= 1
                                        let isOldFrozenStub = row.frozen == true && bLen <= 50 && evCnt == 0
                                        return isTinyAbsorbed || isOldFrozenStub
                                    }.sorted { a, b in
                                        let fa = a.frozen == true ? 0 : 1
                                        let fb = b.frozen == true ? 0 : 1
                                        if fa != fb { return fa < fb }
                                        let ea = a.evidenceCount ?? 99
                                        let eb = b.evidenceCount ?? 99
                                        if ea != eb { return ea < eb }
                                        return (a.bodyLength ?? 999) < (b.bodyLength ?? 999)
                                    }
                                    let retire: [Object] = retireRows.prefix(6).map { row in
                                        [
                                            "id": row.id, "title": String(row.label.prefix(80)),
                                            "frozen": row.frozen == true,
                                            "body_len": row.bodyLength ?? 0, "evidence_count": row.evidenceCount ?? 0,
                                        ] as Object
                                    }
                                    if !retire.isEmpty {
                                        value["retire_candidates"] = retire
                                        value["retire_candidates_hint"] = "以上仅为极短、低证据、已被主项目卡吸收的已完结(state=4)旧存根候选（已按证据最少与正文最短排序）。每轮通常只需审慎清理 0–5 张确实无独立检索价值的旧存根；凡研究评测/版本发布/近期交付或仍有跟进的完结卡一律保留，严禁大面积清空。"
                                    }
                                    // Surface same-category same-frozen duplicate pairs (active+active & frozen+frozen) using title score + bigram containment + body overlap (excluding boilerplate people body matches).
                                    func titleBigrams(_ s: String) -> Set<String> {
                                        let chars = Array(s)
                                        guard chars.count >= 2 else { return [] }
                                        var out = Set<String>()
                                        for k in 0..<(chars.count - 1) { out.insert(String(chars[k...(k + 1)])) }
                                        return out
                                    }
                                    var scoredDups = [(rank: Double, obj: Object)]()
                                    for i in 0..<allMems.count {
                                        let a = allMems[i]
                                        let ka = MemoryMatch.Key(a.label)
                                        guard ka.compact.count >= 2 else { continue }
                                        let ga = titleBigrams(ka.compact)
                                        for j in (i + 1)..<allMems.count {
                                            let b = allMems[j]
                                            guard a.source == b.source, a.frozen == b.frozen else { continue }
                                            if a.source == "tasks" && a.isOpen != b.isOpen { continue }
                                            let isPeople = a.source == "people"
                                            if isPeople {
                                                let comb = a.body + " " + b.body
                                                if comb.contains("未核实") || comb.contains("存疑") || comb.contains("待本人确认") { continue }
                                            }
                                            let kb = MemoryMatch.Key(b.label)
                                            guard kb.compact.count >= 2 else { continue }
                                            let sc = ka.score(kb)
                                            let gb = titleBigrams(kb.compact)
                                            let minG = min(ga.count, gb.count)
                                            let titleContain = (!isPeople && minG >= 3) ? Double(ga.intersection(gb).count) / Double(minG) : 0.0
                                            let hasSubstantiveBody = (a.bodyLength ?? a.body.count) >= 25 && (b.bodyLength ?? b.body.count) >= 25
                                            let bodyOv = (!isPeople && hasSubstantiveBody) ? OddotMCP.overlapRatio(a.body, b.body) : 0.0
                                            let bothFrozen = a.frozen == true && b.frozen == true
                                            let match: Bool
                                            if isPeople {
                                                match = sc >= 75
                                            } else if bothFrozen {
                                                match = sc >= 72 || titleContain >= 0.65
                                            } else {
                                                let isTask = a.source == "tasks"
                                                let isProject = a.source == "projects"
                                                match = (isTask && sc >= 52)
                                                    || (isProject && (sc >= 42 || titleContain >= 0.50))
                                                    || titleContain >= 0.48
                                                    || bodyOv >= 0.22
                                            }
                                            if match {
                                                let rank = Double(sc) + titleContain * 40.0 + bodyOv * 60.0
                                                var entry: Object = [
                                                    "left": a.id, "right": b.id, "score": sc,
                                                    "category": a.source ?? "",
                                                    "left_title": String(a.label.prefix(60)),
                                                    "right_title": String(b.label.prefix(60)),
                                                    "left_paired": a.paired == true, "right_paired": b.paired == true,
                                                ]
                                                if bothFrozen { entry["both_frozen"] = true }
                                                scoredDups.append((rank, entry))
                                            }
                                        }
                                    }
                                    if !scoredDups.isEmpty {
                                        let topDups = scoredDups.sorted { $0.rank > $1.rank }.prefix(10).map(\.obj)
                                        value["duplicate_candidates"] = topDups
                                        value["duplicate_candidates_hint"] = "以上为同类别同态重复候选卡（已排除跨态混并及未核实人物）。请核对正文：凡确认指向同一项目（含非冷冻的已归档旧项目快照并入主项目卡）、同一件事的同状态任务卡、或同一主题的两张冻结旧卡（both_frozen=true），请主动用 merges(keep, from, body, reason) 合并，优先保留绑定待办或标题简洁的主卡。"
                                    }
                                } else {
                                    for row in value["items"] as? [Object] ?? [] {
                                        if let id = row["id"] as? String, let ref = row["ref"] as? String {
                                            exposed[id] = ref
                                            if let src = row["source"] as? String {
                                                exposedSources[id] = src
                                                exposedSources[ref] = src
                                            }
                                        }
                                    }
                                }
                            } else if indexed && ["timeline_search","timeline_context","timeline_overview","evidence_get"].contains(method) {
                                let file = path.resolvingSymlinksInPath().appendingPathComponent(FirstDreamIndex.filename)
                                value = try FirstDreamReader.query(file:file,method:method,args:args)
                                for row in value["items"] as? [Object] ?? [] {
                                    if let id=row["id"] as? String,let ref=row["ref"] as? String { exposed[id]=ref }
                                }
                            } else if indexed && revising && method=="draft_read" {
                                let bytes = try LocalConnector.read(path.appendingPathComponent("draft.json"),max:1_048_576)
                                let text = String(decoding:bytes,as:UTF8.self)
                                let offset = args["offset"] as? Int ?? 0
                                guard Set(args.keys).isSubset(of:["offset"]), (0...text.count).contains(offset) else {
                                    throw MemoryTools.Issue.invalidArguments
                                }
                                var slice:Object=["text":String(text.dropFirst(offset).prefix(8000))]
                                if text.count > offset+8000 {slice["next_offset"]=offset+8000}
                                value=slice
                            } else {
                                value = try search(corpus, p)
                            }
                            inspector.observe(p["name"] as? String ?? "",args:p["arguments"] as? Object ?? [:],result:value)
                            if (indexed || delta) && (name=="timeline_search" || name=="memory_lookup"),let last=inspector.lastStep {
                                if last.returned==0 && name=="timeline_search" {
                                    value["hint"]="No matches. Try fewer filters or queries with synonyms. Use timeline_overview for valid sources and topics."
                                } else if (last.priorResults ?? 0)==last.returned && last.returned > 0 {
                                    value["hint"]=name=="memory_lookup"
                                        ? "All returned cards were already read in this pass. Do not re-read the same memory pages."
                                        : "All returned events already read. Reuse their ids directly. Try another topic, sample=true or next_offset if you need new evidence."
                                } else if DeepSeekHarness.isActive && name=="memory_lookup" {
                                    let totalMemCount = corpus.filter { $0.collection == "memory" }.count
                                    let inspectedMemCount = inspector.inspected.filter { $0.hasPrefix("m") }.count
                                    if totalMemCount > 0 && inspectedMemCount >= totalMemCount {
                                        value["hint"] = "All \(totalMemCount) memories have already been read in full this pass. Reuse earlier results or memory_catalog instead of making further memory_lookup calls."
                                    }
                                }
                            }
                            if indexed,let hint=staging?.reminder(after:inspector.queryCount,plan:plan) {value["next_step"]=hint}
                            if contract?.stage != nil {
                                try? data(inspector.receipt).write(to:path.appendingPathComponent("audit.json"),options:.atomic)
                            }
                        }
                        if let rows=value["results"] as? [Object],["memory_save","memory_decide","memory_create","dream_changes"].contains(name) {
                            for row in rows where row["status"] as? String=="fix" {
                                let op = (row["tool"] as? String).flatMap { OddotMCP.writes.contains($0) ? "." + $0 : nil } ?? ""
                                let index = (row["index"] as? Int).map { "[\($0)]" } ?? ""
                                inspector.reject(name + op + index + "." + Self.issueField(row["error"] as? String))
                            }
                            try data(inspector.receipt).write(to:path.appendingPathComponent("audit.json"),options:.atomic)
                        }
                        if let notice = deadlineNotice() { value["soft_deadline_notice"] = notice }
                        guard JSONSerialization.isValidJSONObject(value) else {throw DreamInspector.Rejection("Unable to encode this page. Request a smaller result.")}
                        let encoded = try JSONSerialization.data(withJSONObject: value)
                        reply["result"] =
                            [
                                "content": [["type": "text", "text": String(decoding: encoded, as: UTF8.self)]],
                                "isError": false,
                            ] as Object
                    } catch {
                        let detail=(error as? DreamInspector.Rejection)?.message
                        let method=p["name"] as? String ?? ""
                        let safe=capabilities.contains(method) || method==DreamCompletion.name ? method:"unknown"
                        // Only log the operation and error family. A rejection can include private text.
                        let reason = (error as? DreamCompletion.Problem)?.rawValue ?? Self.issueField(detail)
                        inspector.reject(safe + "." + reason)
                        if contract?.stage != nil {
                            try? data(inspector.receipt).write(to:path.appendingPathComponent("audit.json"),options:.atomic)
                        }
                        var message = detail ?? Self.tip(safe, args:p["arguments"] as? Object ?? [:], live:plan != nil)
                        if let notice = deadlineNotice() {
                            message = (try? json(["error": message, "soft_deadline_notice": notice])) ?? message
                        }
                        reply["result"] = ["content": [["type": "text", "text": message]], "isError": true] as Object
                    }
                default: reply["error"] = ["code": -32601, "message": "Method not found"] as Object
                }
                guard var bytes = try? JSONSerialization.data(withJSONObject: reply) else { return }
                bytes.append(10)
                try? FileHandle.standardOutput.write(contentsOf: bytes)
            }
        }
        exit(0)
    }

    static let names = ["timeline_search", "memory_lookup", "todo_lookup", "evidence_get"]
    // A page operates on an immutable snapshot. No item created by dream_complete
    // becomes searchable in that page, so requesting an empty collection cannot help.
    // Never persist model text, query terms or unexpected field names in diagnostics.
    static func issueField(_ message:String?)->String {
        guard var detail = message else { return "invalid_arguments" }
        if let op = OddotMCP.writes.first(where: { detail.hasPrefix($0 + ".") }) {
            detail.removeFirst(op.count + 1)
        }
        let valid = ["title","body","appendBody","category","evidence","state","fields","isPrivate","due",
                     "importance","taskDomain","memoryDomain","peopleGroup","summary","decisions","items",
                     "moments","edits","patches","id","ids","read","frozen","done","text","completionReason",
                     "offset","limit","text_offset","links","evidence_missing","evidence_unknown","evidence_unread"]
        if let field = valid.first(where: { detail.hasPrefix($0+":") || detail.hasPrefix($0+"[") }) { return field }
        if detail.hasPrefix("Review can only") { return "protected_change" }
        if detail.hasPrefix("This record is frozen") { return "frozen_record" }
        if detail.hasPrefix("Use an array") { return "batch_shape" }
        if detail.hasPrefix("Expected fields") { return "row_shape" }
        if detail.hasPrefix("due / taskDomain") { return "task_fields" }
        if detail.contains("unsupported field.") { return "unsupported_field" }
        return "needs_correction"
    }
    static func tip(_ tool:String,args:Object,live:Bool)->String {
        switch tool {
        case "evidence_get":
            return "Use id for one event, or ids for multiple events, following next_offset with the same ids. For a continuation use id and text_offset only. For neighbors use id and radius (1–12)."
        case "timeline_search","timeline_overview":
            if args["sample"] as? Bool==true {return "Sample spans the selection. Omit offset and text_offset, or turn off sample for pagination."}
            return "Use a positive limit, offset ≥ 0 and YYYY-MM-DD dates. Use a group ID such as g1 for topic. Use timeline_search for multiple queries."
        case "memory_lookup","todo_lookup":
            return "Use query or id. Continue a long card with id and text_offset. For pages use next_offset as offset."
        case "dream_complete" where live:
            return "Use summary only to finish. Check references for optional edits, moments and patches. Commit decisions via memory_decide in review."
        default:
            return "Check tools/list for available names and fields. Omit unspecified optional fields."
        }
    }
    static func definitions(stage:DreamStage?,corpus:[DreamRow])->[Object] {
        guard stage == .initial else{return definitions}
        let memory=corpus.contains{$0.collection=="memory"}
        let todo=corpus.contains{$0.collection=="todo"}
        return definitions.filter {
            switch $0["name"] as? String {
            case "memory_lookup":return memory
            case "todo_lookup":return todo
            default:return true
            }
        }
    }
    static var definitions: [Object] {
        zip(
            names,
            [
                "Find events or AI-session user messages by literal query, source or local day; ordered oldest first.",
                "Recall all authorized memories including frozen records by query, category or ID. Search for [frozen] to find dormant evidence.",
                "Find existing to-dos and their completion status.",
                "Read original sources. Pass one event id or ref in id, or pass ids and follow next_offset with the same list. Use an individual id for long continuations.",
            ]
        ).map { name, desc in
            let str = ["type": "string", "maxLength": 160] as Object
            var fields: Object = [
                "id": str, "source": str, "query": str, "day": str,
                "limit": [
                    "type": "integer", "minimum": 1, "maximum": 48,
                    "description": "Page size (1–48). Use 48 for full paginated sweeps.",
                ] as Object,
                "offset": ["type": "integer", "minimum": 0] as Object,
                "text_offset": [
                    "type": "integer", "minimum": 0,
                    "description": "With id only. Continue a long result at next_text_offset.",
                ] as Object,
            ]
            if name=="timeline_search" {fields["queries"]=["type":"array","items":str,"minItems":1] as Object}
            if name=="memory_lookup" || name=="todo_lookup" {
                fields["ids"]=["type":"array","items":str,"minItems":1,"description":"Batch lookup up to 48 IDs in a single call."] as Object
            }
            if name=="evidence_get" {
                fields["source"]=nil; fields["query"]=nil; fields["day"]=nil
                fields["ids"]=["type":"array","items":str,"minItems":1] as Object
            }
            return [
                "name": name, "description": desc,
                "annotations": ["readOnlyHint": true, "openWorldHint": false, "destructiveHint": false],
                "inputSchema": [
                    "type": "object", "properties": fields, "additionalProperties": false,
                    "required": [String](),
                ] as Object,
            ]
        }
    }
    static func search(_ rows: [DreamRow], _ p: Object) throws -> Object {
        guard let name = p["name"] as? String, let k = names.firstIndex(of: name) else {
            throw MemoryTools.Issue.invalidArguments
        }
        var a = p["arguments"] as? Object ?? [:]
        if k == 3 { a = try OddotMCP.evidenceArguments(a) }
        if (k == 1 || k == 2 || k == 3), a["ids"] != nil {
            let page = try OddotMCP.evidencePage(a)
            let wanted = Set(page.ids)
            let targetCollection = ["event", "memory", "todo", "event"][k]
            var byKey = [String: DreamRow]()
            for row in rows where row.collection == targetCollection {
                if wanted.contains(row.id) { byKey[row.id] = row }
                if let key = row.ref, wanted.contains(key) { byKey[key] = row }
            }
            var items = [Object](), missing = [String]()
            for ref in page.ids {
                guard let row = byKey[ref] else { missing.append(ref); continue }
                let result = try search([row], ["name": name, "arguments": ["id": ref]])
                if let match = (result["items"] as? [Object])?.first { items.append(match) }
                else { missing.append(ref) }
            }
            var value: Object = ["items": items, "unavailable": missing]
            value["next_offset"] = page.next
            return value
        }
        var words=[String]()
        if k==0,let raw=a.removeValue(forKey:"queries") {
            guard let terms=raw as? [String],!terms.isEmpty,terms.allSatisfy({!$0.isEmpty && $0.count<=160}) else {throw MemoryTools.Issue.invalidArguments}
            words=terms
        }
        let offset = a["offset"] as? Int ?? 0
        let position = a["text_offset"] as? Int ?? 0
        let limit = min(48,a["limit"] as? Int ?? 8)
        guard limit>0, a["limit"] == nil || a["limit"] is Int, a["offset"] == nil || a["offset"] is Int, offset >= 0, offset <= 1_000_000, position >= 0, position <= 1_000_000,
            a["text_offset"] == nil || (a["text_offset"] is Int && a["id"] is String && offset == 0),
            a.keys.allSatisfy({ ["offset", "limit", "source", "query", "day", "id", "text_offset"].contains($0) }),
            a.filter({ $0.key != "offset" && $0.key != "limit" && $0.key != "text_offset" }).allSatisfy({
                ($0.value as? String)?.count ?? 999 < 161
            }),
            k != 3 || a["id"] as? String != nil
        else { throw MemoryTools.Issue.invalidArguments }
        let q = a["query"] as? String ?? ""
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        var out = [Object]()
        var skipped = 0
        for row in rows where row.collection == ["event", "memory", "todo", "event"][k] {
            if let key = a["id"] as? String, row.id != key && row.ref != key { continue }
            if let source = a["source"] as? String, row.source != source { continue }
            if let stamp = a["day"] as? String, row.at.map({ f.string(from: $0) }) != stamp { continue }
            guard
                q.isEmpty
                    || [row.id, row.label, row.body].contains(where: { $0.localizedCaseInsensitiveContains(q) })
                    || ((k==1 || k==2) && MemoryMatch.Key(q).score(.init(row.label))>=75)
            else { continue }
            if !words.isEmpty && !words.contains(where:{row.label.localizedCaseInsensitiveContains($0) || row.body.localizedCaseInsensitiveContains($0)}) {continue}
            if skipped < offset {
                skipped += 1
                continue
            }
            if out.count == limit { return ["items": out, "next_offset": offset + limit] }
            let text = String(row.body.dropFirst(position).prefix(k == 0 ? 1200 : 5400))
            var value: Object = ["id": row.id, "title": row.label, "text": text]
            if position + text.count < row.body.count { value["next_text_offset"] = position + text.count }
            value["date"] = row.at?.formatted(.iso8601)
            if let at = row.at, row.collection == "event" {
                let lf = DateFormatter()
                lf.locale = Locale(identifier: "en_US_POSIX")
                lf.timeZone = .current
                lf.dateFormat = "yyyy-MM-dd HH:mm"
                value["local_time"] = lf.string(from: at) + " (\(TimeZone.current.identifier))"
            }
            value["source"] = row.source
            value["ref"] = row.ref
            value["mine"] = row.mine
            value["citations"] = row.citations
            value["archivedInto"] = row.archivedInto
            value["keepWithTodo"] = row.paired
            value["frozen"] = row.frozen
            out.append(value)
        }
        return ["items": out]
    }

    static func run(_ prompt: String, corpus: [DreamRow], contract: DreamCompletion.Contract? = nil,
                    deepReview: Bool = false, discovery: FirstDreamRound? = nil, carry: FirstDreamCarry? = nil,
                    carryFile: URL? = nil, deltaIndex: DreamDeltaIndex? = nil) async throws
        -> Reply
    {
        guard prompt.utf8.count < DreamPromptBudget.hardLimit, let binary = Bundle.main.executableURL else { throw WorkIssue.tooLarge }
        let delta = contract?.deltaMode == true
        guard delta == (deltaIndex != nil), !delta || (discovery == nil && contract?.indexed != true
            && contract?.plan == nil && contract?.kind == .organize && contract?.stage != nil)
        else { throw DreamCompletion.Problem.task_changed }
        let outgoing: String
        let activeAgent: WorkAgent = DeepSeekHarness.isActive ? .claude : .codex
        if let hooks = ModelInputHooks(.dream, activeAgent) {
            do { outgoing = try await hooks.apply(prompt, limit: DreamPromptBudget.hardLimit - 1) }
            catch WorkIssue.tooLarge { throw ModelInputHooks.Blocked() }
        } else { outgoing = prompt }
        let prompt = outgoing
        let id = UUID()
        let fm = FileManager.default
        let dir = folder(id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        var progress: DeltaProgress?
        defer {
            if let progress, let carryFile, let snapshot = progress.read() {
                let saved = DeltaProgress(context: progress.context, snapshot: snapshot)
                try? data(saved).write(to: carryFile, options: .atomic)
            } else if !delta, let carry, let carryFile { carry.capture(from: dir, to: carryFile) }
        }
        if let stage=carry?.stage {try stage.write(to:dir.appendingPathComponent("staged.json"),options:.atomic)}
        if let decisions=carry?.decisions {try decisions.write(to:dir.appendingPathComponent("decisions.json"),options:.atomic)}
        if let log=carry?.audit {try data(log).write(to:dir.appendingPathComponent("audit.json"),options:.atomic)}
        let started = Date()
        func makeTrace()->DreamTrace {
            var trace=DreamTrace()
            trace.audit=(try? Data(contentsOf:dir.appendingPathComponent("audit.json"))).flatMap{try? JSONDecoder().decode(DreamAudit.self,from:$0)}
            trace.elapsed=Date().timeIntervalSince(started)
            trace.effort=deepReview ? "xhigh":nil
            return trace
        }
        if let discovery {
            try fm.linkItem(at:discovery.index.file,to:dir.appendingPathComponent(FirstDreamIndex.filename))
            if let draft=discovery.draft {
                guard fm.createFile(atPath:dir.appendingPathComponent("draft.json").path,contents:Data(draft.utf8),
                                    attributes:[.posixPermissions:0o400]) else {throw MemoryTools.Issue.unavailable}
            }
        }
        var inventory = delta ? corpus.filter { $0.collection != "event" } : corpus
        if let writer=discovery?.writer {inventory+=await writer.catalog}
        let bytes = try data(inventory)
        if let deltaIndex, let contract {
            let file = dir.appendingPathComponent(DreamDeltaIndex.filename)
            let properties = try deltaIndex.file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard properties.isRegularFile == true, properties.isSymbolicLink != true else { throw MemoryTools.Issue.unavailable }
            try fm.copyItem(at: deltaIndex.file, to: file)
            try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
            if let carryFile {
                progress = try resumeDelta(carryFile, id: id, contract: contract, corpus: bytes, index: deltaIndex)
            }
        }
        guard bytes.count <= 128 * 1024 * 1024,
            fm.createFile(
                atPath: dir.appendingPathComponent("corpus.json").path, contents: bytes,
                attributes: [.posixPermissions: 0o600])
        else { throw WorkIssue.tooLarge }
        if var contract {
            if DeepSeekHarness.isActive { contract.deepSeekMode = true }
            try JSONEncoder().encode(contract).write(
                to: dir.appendingPathComponent("contract.json"), options: .atomic)
        }
        let watcher:Task<Void,Never>?=discovery?.writer.map{ writer in
            Task { @MainActor in
                while !Task.isCancelled {
                    if fm.fileExists(atPath:dir.appendingPathComponent("batch-request.json").path) {writer.handle(dir)}
                    do {try await Task.sleep(for:.milliseconds(100))}catch{return}
                }
            }
        }
        defer {watcher?.cancel()}
        if DeepSeekHarness.isActive {
            if let activity=discovery?.activity {await activity.begin(dir.appendingPathComponent("audit.json"),attempt:contract?.attempt ?? 1,prior:carry?.audit)}
            let timeout: Double? = delta ? 900 : (discovery == nil ? 780 : 2400)
            return try await withTaskCancellationHandler(operation: {
                try await DeepSeekHarness.runDream(
                    prompt: prompt, dir: dir, binary: binary, jobID: id,
                    contract: contract, delta: delta, timeout: timeout, makeTrace: makeTrace)
            }, onCancel: { watcher?.cancel() })
        }
        var args = WorkBridge.arguments(.codex, access: .restricted, assistant: true)
        args.removeLast()
        if deepReview,let i = args.firstIndex(where:{$0.hasPrefix("model_reasoning_effort=")}) {
            args[i] = "model_reasoning_effort=\"xhigh\""
        }
        args += [
            "-c", "mcp_servers.\(OddotEdition.mcpDreamServerName).command=" + (try json(binary.path)),
            "-c", "mcp_servers.\(OddotEdition.mcpDreamServerName).args=" + (try json(["--dream-mcp", id.uuidString])),
            "-c", "mcp_servers.\(OddotEdition.mcpDreamServerName).required=true", "-",
        ]
        let payload: Data
        do {
            if let activity=discovery?.activity {await activity.begin(dir.appendingPathComponent("audit.json"),attempt:contract?.attempt ?? 1,prior:carry?.audit)}
            // Delta deadlines are advisory. Explicit cancellation still stops the child.
            let timeout: Double? = delta ? nil : (discovery == nil ? 780 : 2400)
            payload = try await withTaskCancellationHandler(operation:{try await WorkBridge.invoke("codex", args, at: dir, input: prompt + "\n",
                timeout:timeout,assistantProvider:true,compactToolLog:delta || discovery != nil)},onCancel:{watcher?.cancel()})
        } catch WorkIssue.contentRestricted { throw WorkIssue.contentRestricted } catch WorkIssue.authorization {
            throw WorkIssue.authorization
        } catch {
            try Task.checkCancellation()
            if let contract, fm.fileExists(atPath: dir.appendingPathComponent("submitted.json").path) {
                let receipt = try DreamCompletion.receive(dir, contract)
                var saved=makeTrace()
                saved.providerOutcome = (error as? WorkIssue) == .failed ? "provider_failed" : "interrupted"
                saved.receiptOutcome = "recovered"
                saved.tools=[DreamCompletion.name]
                return Reply(text:receipt.text,trace:saved)
            }
            if let issue = error as? WorkIssue {
                if issue == .launch || issue == .notInstalled { throw DreamInterruption.startup }
                if issue == .timeout { throw DreamInterruption.offline }
            }
            if contract != nil, let issue = error as? WorkIssue {
                if issue == .failed { throw DreamCompletion.Problem.provider_failed }
                if issue == .noAnswer { throw DreamCompletion.Problem.missing_receipt }
            }
            throw error
        }
        try Task.checkCancellation()
        if WorkBridge.flagsRestrictedContent(payload) { throw WorkIssue.contentRestricted }
        if WorkBridge.needsLogin(payload) { throw WorkIssue.authorization }
        var trace = makeTrace()
        for line in payload.split(separator: 10) {
            guard let event = WorkBridge.dict(Data(line)) else { continue }
            if event["type"] as? String == "item.completed", let item = event["item"] as? Object,
                let tool = item["tool"] as? String, names.contains(tool) || OddotMCP.writes.contains(tool) || tool=="dream_changes" || FirstDreamReader.names.contains(tool) || FirstDreamStaging.names.contains(tool) || FirstDreamReviewPlan.names.contains(tool) || tool == DreamCompletion.name,
                item["status"] as? String != "failed"
            {
                trace.tools.append(tool)
            }
            if let usage = event["usage"] as? Object {
                if let cached = usage["cached_input_tokens"] as? Int {trace.cachedTokens=(trace.cachedTokens ?? 0)+cached}
                trace.tokensIn += usage["input_tokens"] as? Int ?? 0
                trace.tokensOut += usage["output_tokens"] as? Int ?? 0
            }
        }
        if let contract {
            do {
                let receipt = try DreamCompletion.receive(dir, contract)
                trace.providerOutcome = "completed"
                trace.receiptOutcome = "verified"
                return Reply(text: receipt.text, trace: trace)
            } catch DreamCompletion.Problem.missing_receipt {
                if let cause = DreamInterruption.detect(payload) { throw cause }
                throw DreamCompletion.Problem.missing_receipt
            }
        }
        return Reply(text: try WorkBridge.response(payload, agent: .codex, finalOnly: true), trace: trace)
    }
}
