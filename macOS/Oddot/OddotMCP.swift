import CoreFoundation
import Foundation

/// One field vocabulary for Home, the memory editor and Dreaming. Scope is chosen
/// by the host, never by a model argument. Dreaming uses snapshot IDs and evidence.
enum OddotMCP {
    typealias Object = [String: Any]
    // Home, Work and Dreaming build *authorized* definitions before serializing.
    // Never combine capabilities from unrelated endpoints.
    enum Transport { case mcp, dynamic }
    static func publish(_ tools: [Object], as transport: Transport = .mcp) -> [Object] {
        tools.compactMap { original -> Object? in
            guard let name = original["name"] as? String, let schema = original["inputSchema"] as? Object,
                let description = original["description"] as? String
            else { return nil }
            switch transport {
            case .mcp:
                var tool = original
                tool["type"] = nil
                return tool
            case .dynamic:
                return ["type": "function", "name": name, "inputSchema": schema, "description": description]
            }
        }
    }
    static let privacy =
        "isPrivate defaults to false, independent of memoryDomain. Keep ordinary work progress, tasks, meetings, technical plans, colleagues and partners non-private, even in personal chats or notes. For routine work tasks from messages, meetings or voice notes, summarize only the work action, set taskDomain=work and isPrivate=false explicitly. Never include private quotes or personal details. Keep existing private records private. Mark only friends or family, personal or sensitive matters, private conversations, explicitly confidential nonpublic facts, purely personal life or protected sources private. Work excludes private cards. The authorized audio service can read and edit them. Never save passwords or tokens. Set memoryDomain by the facts."
    static let guidance =
        "isPrivate 控制访问范围，独立于 memoryDomain，默认 false。常规工作信息（项目进度、任务、会议、技术方案、一般协作）及工作上的同事与合作方均设为 false，即使来自个人对话或笔记。按保存的内容判断。微信、飞书、短信、WhatsApp、录音等只是沟通渠道。像复测缺陷、核对排期、整理课程交付材料等普通工作或学习任务，提炼行动和期限，明确写 taskDomain=work、memoryDomain=work、isPrivate=false。更新普通工作卡时省略 isPrivate。不要摘录聊天原文、隐私细节、身份凭证或访问链接。保密项目、个人隐私、无法分离的敏感细节、健康或账单等受保护数据仍设为 true。不确定是否可分享时保留私密，禁止将已有私密卡改为普通。其余以下情况设为 true：私交朋友与家人、个人隐私（健康、财务、情感、敏感身份、私人私密谈话）、明确未公开的保密信息、纯私人生活记录，以及程序指定的受保护来源。私密卡不对 Work 开放，已获完整记忆授权的录音服务可以查询和更新。不保存密码或令牌，另按事实归属填写 memoryDomain（work、life、mixed）。人物标题只写完整姓名或已知称呼，班级、单位、身份和角色放进字段，不擅自补全未知姓名。"
    static func restricted(_ source: String) -> Bool {
        ["wechat", "wechat-export", "cn-bills", "ezbookkeeping", "health-phr", "cn-invoices", "social-snapshots", "state-grid"].contains(source)
    }
    // Communication is evidence, not a sensitivity label. Only a work task
    // with an explicit ordinary classification may use this exception. A
    // patch cannot declassify an existing card, even if its domain changes.
    private static let communication: Set<String> = [
        "wechat", "wechat-export", "just-press-record", "feishu", "messages", "whatsapp",
    ]
    static func protectDreamCard(_ fields: Object, sources: [String], existing: MemoryRecord? = nil,
                                 deepSeekIntake: Bool = false) -> Bool {
        if fields["isPrivate"] as? Bool == true { return true }
        let category = existing?.category.rawValue ?? fields["category"] as? String
        let flagged = sources.filter { restricted($0) || (deepSeekIntake && personalSources.contains($0)) }
        guard !flagged.isEmpty else { return false }
        if deepSeekIntake && category == "knowledge" && fields["isPrivate"] as? Bool == false {
            return flagged.contains(where: restricted)
        }
        guard category == "tasks", flagged.allSatisfy(communication.contains),
              !sources.contains(where: { personalSources.contains($0) && !communication.contains($0) })
        else { return true }
        let domains = [fields["taskDomain"] as? String, fields["memoryDomain"] as? String,
                       existing?.taskDomain, existing?.memoryDomain].compactMap { $0 }
        guard !domains.isEmpty, domains.allSatisfy({ $0 == "work" }) else { return true }
        if let existing { return existing.isPrivate }
        return fields["isPrivate"] as? Bool != false
    }

    static let writes = ["memory_create", "memory_update", "todo_create", "todo_update"]
    static let id: Object = ["type": "string", "minLength": 1, "description": "Use the ID returned by this session."]
    static let evidence: Object = [
        "type": "array", "items": id,
        "description": "Event IDs or refs from this window. Check evidence before citing.",
    ]
    static func shape(_ p: Object, _ need: [String]) -> Object {
        ["type": "object", "properties": p, "required": need, "additionalProperties": false]
    }
    static func list(_ item: Object) -> Object { ["type": "array", "items": item] }
    static func local(_ name: String, _ description: String, _ schema: Object, read: Bool = false) -> Object {
        [
            "name": name, "description": description, "inputSchema": schema,
            "annotations": [
                "readOnlyHint": read, "destructiveHint": false, "openWorldHint": false, "idempotentHint": true,
            ],
        ]
    }
    /// Dreaming references are local to its authorized snapshot. A new: reference
    /// is never resolved against a pre-existing card, even on a replay.
    static func newProjectRefs(_ edits: [Object], source: (String) -> String?) -> Set<String> {
        var seen = Set<String>(), ambiguous = Set<String>()
        for edit in edits {
            guard edit["tool"] as? String == "memory_create", let args = edit["arguments"] as? Object,
                  args["category"] as? String == "projects", let title = args["title"] as? String else { continue }
            let key = "new:" + title.trimmingCharacters(in: .whitespacesAndNewlines)
            let sources = (edit["evidence"] as? [String] ?? []).compactMap(source)
            if !seen.insert(key).inserted || (args["state"] as? Int ?? 0) >= 3
                || protectDreamCard(args, sources: sources) { ambiguous.insert(key) }
        }
        return seen.subtracting(ambiguous)
    }

    static func checkProject(_ value: Object, tool: String, corpus: [DreamRow], staged: Set<String>? = nil) throws {
        guard let raw = value["projectID"] else { return }
        guard let ref = raw as? String, !ref.isEmpty, ref.unicodeScalars.count <= 304,
              !ref.utf8.contains(0), value["isPrivate"] as? Bool != true,
              (value["evidence"] as? [String])?.isEmpty == false
        else { throw DreamInspector.Rejection("projectID requires a non-private task and original evidence.") }
        if tool.hasSuffix("_update") {
            guard let row = corpus.first(where: { $0.id == value["id"] as? String }),
                  row.collection == "todo" || (row.collection == "memory" && row.source == "tasks")
            else { throw DreamInspector.Rejection("projectID: target a task or to-do.") }
        } else if tool == "memory_create", value["category"] as? String != "tasks" {
            throw DreamInspector.Rejection("projectID: tasks and to-dos only.")
        }
        guard (ref.hasPrefix("new:") && ref.count > 4 && (staged?.contains(ref) ?? true)) || corpus.contains(where: {
            $0.id == ref && $0.collection == "memory" && $0.source == "projects" && $0.frozen != true && $0.isOpen != false
        }) else { throw DreamInspector.Rejection("projectID: use an active project ID from memory_lookup or new: followed by the new project's exact title.") }
    }

    static func action(_ name: String, requireEvidence: Bool = true, projectLinks: Bool = false) -> Object {
        let original = AssistantEdits.definitions.first { $0["name"] as? String == name }?["inputSchema"] as? Object
        var fields = original?["properties"] as? Object ?? [:]
        let update = name.hasSuffix("_update")
        let memory = name.hasPrefix("memory")
        let accepted: Set<String>
        switch name {
        case "memory_create":
            accepted = [
                "title", "category", "body", "fields", "peopleGroup", "state", "importance", "taskDomain",
                "memoryDomain", "due", "isPrivate",
            ]
        case "memory_update":
            accepted = [
                "body", "appendBody", "fields", "peopleGroup", "state", "importance", "taskDomain", "memoryDomain",
                "due", "isPrivate", "frozen",
            ]
        case "todo_create": accepted = ["text", "priority", "taskDomain", "due"]
        default: accepted = ["text", "priority", "taskDomain", "due", "done"]
        }
        fields = fields.filter { accepted.contains($0.key) }
        if memory {
            fields["body"] = ["type": "string", "minLength": 1, "maxLength": update ? 32000 : 15000] as Object
        }
        var required = update ? ["id"] : (memory ? ["category", "title", "body"] : ["text"])
        if update {
            fields["id"] = id
            fields["done"] =
                ["type": "boolean", "enum": [true], "description": "Propose completion for user confirmation."]
                as Object
            fields["completionReason"] = ["type": "string", "minLength": 1, "maxLength": 240] as Object
            if memory {
                fields["read"] = ["type": "boolean", "enum": [true]] as Object
                fields["frozen"] =
                    ["type": "boolean", "enum": [false], "description": "Restore only with new evidence."] as Object
                fields["isPrivate"] =
                    ["type": "boolean", "enum": [true], "description": "Protect. Cannot unmark private records."]
                    as Object
            }
        }
        if projectLinks {
            fields["projectID"] = [
                "type": "string", "minLength": 1, "maxLength": 304,
                "description": "Tasks and to-dos only. Active public project ID from this run, or new: plus the exact title of a project created in this batch. Cite direct evidence. Omit when uncertain. For old tasks cite their original source.",
            ] as Object
        }
        fields["evidence"] = evidence
        if !update || requireEvidence { required.append("evidence") }
        return shape(fields, required)
    }
    static func supported(_ contract: DreamCompletion.Contract) -> Bool {
        contract.kind == .organize && contract.stage != nil
            && (contract.indexed != true || contract.plan?.review == true)
    }
    static func needsEvidence(_ stage: DreamStage?) -> Bool { stage != .audit && stage?.consolidates != true }
    static func actions(_ contract: DreamCompletion.Contract, corpus: [DreamRow]) -> [Object] {
        if contract.plan?.review == false {
            return [
                local(
                    "memory_create",
                    "Save one memory immediately. Equivalent to one memory_save item. Check its receipt.",
                    action("memory_create"))
            ]
        }
        guard supported(contract) else { return [] }
        var result = [Object]()
        for name in writes {
            if name.hasSuffix("_update")
                && !corpus.contains(where: { $0.collection == (name == "todo_update" ? "todo" : "memory") })
            {
                continue
            }
            let purpose = [
                "memory_create": "Propose one new card (people, projects, tasks, knowledge or life).",
                "memory_update": "Propose changes to an existing memory. Use body or appendBody.",
                "todo_create": "Propose one new action for the user.",
                "todo_update": "Propose a change to a to-do. Completion requires user confirmation.",
            ][name]!
            result.append(
                local(
                    name,
                    purpose
                        + " Staged until dream_complete. Repeating the same target replaces its proposal. Do not repeat it in the final response.",
                    action(name, requireEvidence: needsEvidence(contract.stage), projectLinks: true)))
        }
        var batch: Object = ["discard": id]
        for tool in result {
            if let key = tool["name"] as? String, let schema = tool["inputSchema"] as? Object {
                batch[key] = list(schema)
            }
        }
        result.append(
            local(
                "dream_changes",
                "Batch many operations, e.g. memory_update:[{id,appendBody,evidence},…]. Same flat arguments as each tool. Only retry fix rows. Call with no arguments to inspect, or discard a pending key. Changes apply only at dream_complete.",
                shape(batch, [])))
        return result
    }
    // This is also used by the compatibility form in dream_complete.
    static func editItem() -> Object {
        let options = ["memory_create", "todo_create"].map { name -> Object in
            var args = action(name, projectLinks: true)
            var fields = args["properties"] as! Object
            fields["evidence"] = nil
            args["properties"] = fields
            args["required"] = (args["required"] as! [String]).filter { $0 != "evidence" }
            return shape(
                ["tool": ["type": "string", "enum": [name]] as Object, "arguments": args, "evidence": evidence],
                ["tool", "arguments", "evidence"])
        }
        return ["anyOf": options]
    }
    static func patchItem(_ stage: DreamStage?) -> Object {
        ["anyOf": ["memory_update", "todo_update"].map { action($0, requireEvidence: needsEvidence(stage), projectLinks: true) }]
    }
    static func explainInvalidFields(_ args: Object, stage: DreamStage?, corpus: [DreamRow]) throws {
        let records = Set(corpus.filter { $0.collection != "event" }.map(\.id))
        let evidence = Set(corpus.filter { $0.collection == "event" }.flatMap { [$0.id, $0.ref ?? $0.id] })
        for field in ["patches", "edits", "moments"] {
            guard let raw = args[field] else { continue }
            guard let rows = raw as? [Object] else {
                throw DreamInspector.Rejection("\(field): expected an array of objects.")
            }
            for (n, item) in rows.enumerated() {
                let key = "\(field)[\(n)]"
                if field == "patches", !records.contains(item["id"] as? String ?? "") {
                    throw DreamInspector.Rejection("\(key).id: use an existing memory or to-do ID.")
                }
                if field == "moments" && (item["title"] as? String ?? "").isEmpty {
                    throw DreamInspector.Rejection("\(key).title: provide a short event title.")
                }
                if field == "edits",
                    !(item["arguments"] is Object
                        && ["memory_create", "todo_create"].contains(item["tool"] as? String ?? ""))
                {
                    throw DreamInspector.Rejection(
                        "\(key): use tool, arguments, evidence or call memory_create / todo_create directly.")
                }
                if field == "patches" && !needsEvidence(stage) && item["evidence"] == nil { continue }
                guard let refs = item["evidence"] as? [String], !refs.isEmpty, Set(refs).isSubset(of: evidence) else {
                    throw DreamInspector.Rejection(
                        "\(key).evidence: use available event IDs. Complete long evidence with evidence_get.")
                }
            }
        }
    }
    /// Accept the whole selection. Page the response, retaining the input ID order.
    // Optional arguments from dynamic clients can be null. Accept zero as the
    // initial offset for a single record, never discard a request for a later page.
    private static func trigrams(_ text: String) -> Set<String> {
        let stripped = text.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || (0x4E00...0x9FFF).contains($0.value)
        }
        let chars = Array(String(String.UnicodeScalarView(stripped)))
        guard chars.count >= 3 else { return [] }
        var out = Set<String>()
        for i in 0...(chars.count - 3) {
            out.insert(String(chars[i...(i + 2)]))
        }
        return out
    }
    // Each posting and the candidate set per card are bounded, including when
    // thousands of titles or bodies contain the same boilerplate.
    static func duplicateCandidates(_ rows: [DreamRow]) -> [Object] {
        guard DeepSeekHarness.isActive else { return [] }
        struct Features {
            let title: MemoryMatch.Key
            let pairs: Set<String>
            let body: Set<String>
            let group: String
        }
        var features = [Features](), postings = [String: [Int]]()
        var best = [(rank: Double, object: Object)]()
        for (index, row) in rows.enumerated() {
            let title = MemoryMatch.Key(row.label)
            let chars = Array(title.compact)
            let pairs = Set(zip(chars, chars.dropFirst()).map { String($0.0) + String($0.1) })
            let people = row.source == "people"
            let group = [row.source ?? "", String(describing: row.frozen),
                         row.source == "tasks" ? String(describing: row.isOpen) : ""].joined(separator: "/") + "/"
            let body = !people && row.frozen != true && (row.bodyLength ?? row.body.count) >= 25 ? trigrams(row.body) : []
            features.append(Features(title: title, pairs: pairs, body: body, group: group))
            guard chars.count >= 2, !(people && ["未核实", "存疑", "待本人确认"].contains(where: row.body.contains)) else { continue }
            var votes = [Int: Int]()
            func consider(_ term: String, weight: Int) {
                for other in postings[term] ?? [] { votes[other, default: 0] += weight }
                if postings[term]?.count == 4 { postings[term]?.removeFirst() }
                postings[term, default: []].append(index)
            }
            consider(group + "=" + title.compact, weight: 10000)
            for token in pairs { consider(group + "t" + token, weight: 8) }
            for token in body { consider(group + "b" + token, weight: 1) }
            let nearest = votes.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(8)
            for (other, _) in nearest {
                let prior = features[other], left = rows[other]
                guard prior.group == group else { continue }
                let score = prior.title.score(title)
                let minimum = min(prior.pairs.count, pairs.count)
                let containment = !people && minimum >= 3 ? Double(pairs.intersection(prior.pairs).count) / Double(minimum) : 0
                let shared = body.intersection(prior.body).count
                let overlap = Double(shared) / Double(max(1, body.count + prior.body.count - shared))
                let match: Bool
                if people { match = score >= 75 }
                else if row.frozen == true { match = score >= 72 || containment >= 0.65 }
                else {
                    match = (row.source == "tasks" && score >= 52) || (row.source == "projects" && score >= 42)
                        || containment >= 0.48 || overlap >= 0.22
                }
                let rank = Double(score) + containment * 40 + overlap * 60
                guard match, best.count < 10 || rank > (best.last?.rank ?? 0) else { continue }
                var item: Object = ["left": left.id, "right": row.id, "score": score, "category": row.source ?? "",
                    "left_title": String(left.label.prefix(60)), "right_title": String(row.label.prefix(60)),
                    "left_paired": left.paired == true, "right_paired": row.paired == true]
                if row.frozen == true { item["both_frozen"] = true }
                best.append((rank, item))
                best.sort { $0.rank > $1.rank }
                if best.count > 10 { best.removeLast() }
            }
        }
        return best.map(\.object)
    }

    static func overlapRatio(_ a: String, _ b: String) -> Double {
        let sa = trigrams(a), sb = trigrams(b)
        guard !sa.isEmpty, !sb.isEmpty else { return 0 }
        let inter = sa.intersection(sb).count
        let union = sa.union(sb).count
        return union > 0 ? Double(inter) / Double(union) : 0
    }
    static func containmentRatio(_ a: String, _ b: String) -> Double {
        let sa = trigrams(a), sb = trigrams(b)
        let denom = min(sa.count, sb.count)
        guard denom >= 6 else { return 0 }
        return Double(sa.intersection(sb).count) / Double(denom)
    }
    static let personalSources: Set<String> = [
        "wechat-export", "wechat", "just-press-record", "feishu", "messages", "whatsapp",
        "weread", "dida365", "cn-bills", "ezbookkeeping", "health-phr", "cn-invoices",
        "bilibili-shelf", "xiaoyuzhou-podcast", "social-snapshots", "state-grid", "neodb", "cubox",
    ]
    static func sanitizeInternalIDs(_ text: String) -> String {
        var out = text
        let patterns = [
            "（\\s*[mt][0-9]{1,3}\\s*）",
            "\\(\\s*[mt][0-9]{1,3}\\s*\\)",
            "(?<![A-Za-z0-9_])[mt][0-9]{1,3}(?![A-Za-z0-9_])",
        ]
        for pat in patterns {
            if let rx = try? NSRegularExpression(pattern: pat) {
                out = rx.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
            }
        }
        return out.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func checkCleanProse(_ text: String, field: String) throws {
        let forbiddenTokens = [
            "last_agent_review=", "memoryDomain=", "taskDomain=", "archivedInto=",
            "keepWithTodo", "pending_user_confirmation", "links=m",
            "{\"0\":", "{\"1\":", "{\"2\":", "{\"3\":", "{\"4\":", "{\"5\":",
        ]
        if let hit = forbiddenTokens.first(where: { text.contains($0) }) {
            throw DreamInspector.Rejection(
                "\(field): 必须是纯净的自然语言现状摘要，严禁包含内部元数据或 JSON（检测到 `\(hit)`）。分类字段请用独立的 fields 参数传递。"
            )
        }
        if DeepSeekHarness.isActive,
           let rx = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_])[mt][0-9]{1,3}(?![A-Za-z0-9_])"),
           let match = rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text)
        {
            let token = String(text[range])
            throw DreamInspector.Rejection(
                "\(field): 严禁在卡片正文/合并正文中暴露内部编号（检测到 `\(token)`）。请用自然语言名称替代内部编号。"
            )
        }
    }
    static func evidenceArguments(_ input: Object) throws -> Object {
        var a = input.filter { !($0.value is NSNull) }
        if let list = a["ids"] as? [String], list.isEmpty, a["id"] != nil { a["ids"] = nil }
        if a["ids"] != nil {
            guard a["id"] == nil else { throw DreamInspector.Rejection("ids: use either id or ids, not both.") }
            return a
        }
        guard let id = a["id"] as? String, !id.isEmpty, id.count <= 160 else {
            throw DreamInspector.Rejection("id: supply a single event id or an ids array.")
        }
        for key in ["offset", "limit", "text_offset"] {
            guard let raw = a[key] else { continue }
            guard let n = raw as? Int, CFGetTypeID(raw as CFTypeRef) != CFBooleanGetTypeID(),
                key == "offset" ? n == 0 : (key == "limit" ? n > 0 : (0...1_000_000).contains(n))
            else { throw DreamInspector.Rejection("\(key): for a single id omit offset and use next_text_offset as text_offset.") }
            if key != "text_offset" { a[key] = nil }
        }
        return a
    }

    static func evidencePage(_ args: Object) throws -> (ids: [String], next: Int?) {
        let args = args.filter { !($0.value is NSNull) }
        guard let ids = args["ids"] as? [String], !ids.isEmpty,
            ids.allSatisfy({ !$0.isEmpty && $0.count <= 160 })
        else {
            throw DreamInspector.Rejection("ids: supply a nonempty list of event IDs or refs.")
        }
        if let field = Set(args.keys).subtracting(["ids", "offset", "limit", "text_offset"]).sorted().first {
            throw DreamInspector.Rejection("ids: omit \(field) when reading a list. Use id for an individual event.")
        }
        func number(_ field: String, _ fallback: Int) throws -> Int {
            guard let raw = args[field] else { return fallback }
            guard let n = raw as? Int, CFGetTypeID(raw as CFTypeRef) != CFBooleanGetTypeID() else {
                throw DreamInspector.Rejection("\(field): use an integer.")
            }
            return n
        }
        let offset = try number("offset", 0)
        let limit = try number("limit", 48)
        guard limit > 0 else { throw DreamInspector.Rejection("limit: use a positive page size.") }
        guard try number("text_offset", 0) == 0 else {
            throw DreamInspector.Rejection("Continue a long result with id and text_offset.")
        }
        guard (0...ids.count).contains(offset) else {
            throw DreamInspector.Rejection("offset: use next_offset from the previous page.")
        }
        let end = min(ids.count, offset + min(limit, 48))
        return (Array(ids[offset..<end]), end < ids.count ? end : nil)
    }
}

/// An individual Dreaming process plans against an immutable snapshot. The
/// only lasting mutation for a normal window is the host's checked transaction.
struct DreamActions {
    typealias Object = OddotMCP.Object
    private var entries = [(key: String, name: String, value: Object)]()
    var stagedMemoryUpdateIDs: Set<String> {
        Set(entries.compactMap { $0.name == "memory_update" ? $0.value["id"] as? String : nil })
    }
    var stagedMemoryUpdateCount: Int {
        entries.filter { $0.name == "memory_update" }.count
    }
    var stagedMemoryMutationCount: Int {
        entries.filter { $0.name == "memory_update" || $0.name == "memory_create" }.count
    }
    private func key(_ name: String, _ args: Object) -> String {
        let target =
            name.hasSuffix("_update")
            ? [args["id"] as? String ?? ""]
            : [args["category"] as? String ?? "", (args["title"] ?? args["text"]) as? String ?? ""]
        return DreamCompletion.digest((try? JSONEncoder().encode([name] + target)) ?? Data())
    }
    @MainActor mutating func call(
        _ name: String, args: Object, contract: DreamCompletion.Contract, corpus: [DreamRow]
    ) throws -> Object {
        typealias Reject = DreamInspector.Rejection
        guard OddotMCP.supported(contract) else { throw Reject("Operation unavailable in this stage.") }
        guard name == "dream_changes" || OddotMCP.writes.contains(name) else {
            throw Reject("Unknown proposal type.")
        }
        if name == "dream_changes" {
            let cleanedArgs = args.filter { !($0.value is NSNull) }
            if cleanedArgs.isEmpty || (cleanedArgs.count == 1 && cleanedArgs["discard"] is String) {
                if let k = cleanedArgs["discard"] as? String { entries.removeAll { $0.key == k } }
                return ["pending": entries.map { ["key": $0.key, "tool": $0.name, "arguments": $0.value] as Object }]
            }
            var normalizedArgs = cleanedArgs
            if DeepSeekHarness.isActive {
                // Keep only valid write keys and auto-wrap single-object payloads to prevent batch_shape rejections.
                normalizedArgs = normalizedArgs.filter { OddotMCP.writes.contains($0.key) }
                for (k, v) in normalizedArgs where v is Object {
                    normalizedArgs[k] = [v]
                }
            }
            guard !normalizedArgs.isEmpty, Set(normalizedArgs.keys).isSubset(of: OddotMCP.writes), normalizedArgs.values.allSatisfy({ $0 is [Any] }) else {
                throw Reject(
                    "Use an array per operation, e.g. memory_update: [{id, appendBody, evidence}]. Use discard separately."
                )
            }
            var results = [Object]()
            var failures = 0
            for operation in OddotMCP.writes {
                guard let rows = normalizedArgs[operation] as? [Any] else { continue }
                for (index, raw) in rows.enumerated() {
                    var row: Object = ["tool": operation, "index": index]
                    do {
                        guard let input = raw as? Object else { throw Reject("Expected fields of one proposal.") }
                        let accepted = try call(operation, args: input, contract: contract, corpus: corpus)
                        row["key"] = accepted["key"]
                        row["status"] = "staged"
                    } catch let issue as Reject {
                        failures += 1
                        row["status"] = "fix"
                        row["error"] = issue.message
                    }
                    results.append(row)
                }
            }
            return ["results": results, "needs_fix": failures, "pending": entries.count]
        }
        var args = args.filter { !($0.value is NSNull) }
        let schema = OddotMCP.action(name, requireEvidence: OddotMCP.needsEvidence(contract.stage), projectLinks: true)
        let fields = schema["properties"] as! Object
        if DeepSeekHarness.isActive {
            let allowedKeys = Set(fields.keys)
            args = args.filter { allowedKeys.contains($0.key) }
        }
        if DeepSeekHarness.isActive && (name == "memory_update" || name == "memory_create") {
            let domain: String = {
                if name == "memory_create" { return args["category"] as? String ?? "" }
                if let id = args["id"] as? String,
                   let row = corpus.first(where: { $0.id == id && $0.collection == "memory" })
                {
                    return row.source ?? ""
                }
                return ""
            }()
            if !domain.isEmpty {
                if args["importance"] != nil && !["tasks", "knowledge"].contains(domain) {
                    args["importance"] = nil
                }
                if args["peopleGroup"] != nil && domain != "people" {
                    args["peopleGroup"] = nil
                }
                if domain != "tasks" {
                    if let td = args["taskDomain"] as? String, args["memoryDomain"] == nil,
                       ["work", "life", "mixed"].contains(td) {
                        args["memoryDomain"] = td
                    }
                    args["taskDomain"] = nil
                    args["due"] = nil
                }
                if let state = args["state"] as? Int, let category = MemoryCategory(rawValue: domain),
                   !category.states.indices.contains(state), !category.states.isEmpty
                {
                    args["state"] = max(0, min(category.states.count - 1, state))
                }
                if let rawFields = args["fields"] as? [String: String] {
                    let maxIdx = ["people": 3, "life": 3, "projects": 4, "knowledge": 4, "tasks": 5][domain] ?? 5
                    var cleaned = [String: String]()
                    for (k, v) in rawFields {
                        let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, let idx = Int(k), (0...maxIdx).contains(idx) else { continue }
                        if domain == "tasks" && args["due"] != nil && k == "3" { continue }
                        cleaned[k] = trimmed
                    }
                    args["fields"] = cleaned.isEmpty ? nil : cleaned
                }
            }
            if let body = args["body"] as? String {
                args["body"] = OddotMCP.sanitizeInternalIDs(body)
            }
            if let append = args["appendBody"] as? String {
                args["appendBody"] = OddotMCP.sanitizeInternalIDs(append)
            }
        }
        for key in schema["required"] as! [String] where args[key] == nil {
            throw Reject("\(name).\(key): field required.")
        }
        for (field, value) in args {
            guard let spec = fields[field] as? Object else {
                throw Reject("\(name).\(field): unsupported field. Check tools/list.")
            }
            if field == "evidence" { continue }
            do { try AssistantEdits.validate([field: value], OddotMCP.shape([field: spec], [])) } catch {
                throw Reject("\(name).\(field): invalid type, length or value. Check tools/list.")
            }
        }
        var evidence = args["evidence"] as? [String] ?? []
        let known = Set(corpus.filter { $0.collection == "event" }.flatMap { [$0.id, $0.ref ?? $0.id] })
        if DeepSeekHarness.isActive && !evidence.isEmpty {
            let verified = evidence.filter { known.contains($0) }
            if !verified.isEmpty {
                evidence = verified
                args["evidence"] = verified
            }
        }
        let needs =
            !name.hasSuffix("_update") || OddotMCP.needsEvidence(contract.stage) || args["done"] != nil
            || args["frozen"] != nil
        guard args["evidence"] == nil || args["evidence"] is [String], !needs || !evidence.isEmpty,
            Set(evidence).isSubset(of: known)
        else { throw Reject("\(name).evidence: use verified event IDs from this run.") }
        try OddotMCP.checkProject(args, tool: name, corpus: corpus)
        if name.hasSuffix("_update") {
            let collection = name == "todo_update" ? "todo" : "memory"
            guard let id = args["id"] as? String,
                let row = corpus.first(where: { $0.id == id && $0.collection == collection })
            else {
                throw Reject("\(name).id: read a valid \(collection) ID in this window.")
            }
            guard !Set(args.keys).isSubset(of: ["id", "evidence", "completionReason"]),
                args["body"] == nil || args["appendBody"] == nil
            else { throw Reject("\(name): supply changes, use body or appendBody, never both.") }
            if args["isPrivate"] as? Bool == false || args["frozen"] as? Bool == true
                || args["read"] as? Bool == false || args["done"] as? Bool == false
            {
                throw Reject("Review can only protect, restore, acknowledge or propose completion.")
            }
            if row.frozen == true && args["frozen"] as? Bool != false {
                throw Reject("This record is frozen. Only restore with evidence.")
            }
            if DeepSeekHarness.isActive && row.frozen == true && args["frozen"] as? Bool == false,
               contract.supersededFrozenIDs?.contains(id) == true
            {
                throw Reject("frozen: Do not unfreeze this archived duplicate; an active same-category card with matching title already exists.")
            }
            if name == "memory_update" {
                if let body = args["body"] as? String { try OddotMCP.checkCleanProse(body, field: "memory_update.body") }
                if let append = args["appendBody"] as? String { try OddotMCP.checkCleanProse(append, field: "memory_update.appendBody") }
                if DeepSeekHarness.isActive && row.emptyBody == true && args["fields"] != nil
                    && args["body"] == nil && args["appendBody"] == nil,
                   let f = args["fields"] as? [String: String]
                {
                    let synthesized = f.sorted { $0.key < $1.key }.map(\.value).joined(separator: "；")
                    if !synthesized.isEmpty {
                        args["body"] = String(synthesized.prefix(160))
                    }
                }
                if DeepSeekHarness.isActive {
                    let domain = row.source ?? ""
                    let maxUpdLen = 295
                    if let body = args["body"] as? String, body.count > maxUpdLen {
                        throw Reject("body: Projected body is \(body.count) chars (max \(maxUpdLen) for \(domain)). Rewrite body concisely as one crisp current-state summary and put details into fields.")
                    }
                    if let append = args["appendBody"] as? String {
                        let projected = (row.bodyLength ?? row.body.count) + append.count + 2
                        if projected > maxUpdLen {
                            throw Reject("appendBody: Appending \(append.count) chars would push card body to ~\(projected) chars (max \(maxUpdLen) for \(domain)). Rewrite `body` concisely as one clean current-state summary instead of stacking appendBody.")
                        }
                    }
                }
                let domain = row.source ?? ""
                if args["importance"] != nil && !["tasks", "knowledge"].contains(domain) {
                    throw Reject("importance: tasks or knowledge only.")
                }
                if args["peopleGroup"] != nil && domain != "people" { throw Reject("peopleGroup: people only.") }
                if (args["due"] != nil || args["taskDomain"] != nil) && domain != "tasks" {
                    throw Reject("due / taskDomain: tasks only.")
                }
                if let state = args["state"] as? Int, let category = MemoryCategory(rawValue: domain),
                    !category.states.indices.contains(state)
                {
                    throw Reject("state: check the zero-based category index.")
                }
            }
            if args["done"] != nil && (args["completionReason"] as? String ?? "").isEmpty {
                throw Reject("completionReason: explain the delivery evidence.")
            }
            if args["done"] != nil && collection == "memory" && !["tasks", "projects"].contains(row.source ?? "") {
                throw Reject("done: only projects, tasks and to-dos.")
            }
        } else {
            var value = args
            value["evidence"] = nil
            var mutableArgs = args
            if name == "todo_create" && DeepSeekHarness.isActive && contract.stage == .late,
               let horizon = contract.currentHorizon,
               let dueStr = value["due"] as? String
            {
                let iso = ISO8601DateFormatter()
                iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let isoBasic = ISO8601DateFormatter()
                isoBasic.formatOptions = [.withInternetDateTime]
                let dayFmt = DateFormatter()
                dayFmt.locale = Locale(identifier: "en_US_POSIX")
                dayFmt.dateFormat = "yyyy-MM-dd"
                let parsed = iso.date(from: dueStr) ?? isoBasic.date(from: dueStr) ?? dayFmt.date(from: String(dueStr.prefix(10)))
                let startOfToday = Calendar.current.startOfDay(for: horizon)
                if let parsed, parsed < startOfToday {
                    let todayLabel = dayFmt.string(from: horizon)
                    throw Reject("due: This late-backfill todo due (\(dueStr)) is already past due relative to today (\(todayLabel)). Do not create expired todos in historical backfill; record durable facts in a memory card instead.")
                }
            }
            if name == "memory_create",
                (value["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                throw Reject("memory_create.body: supply a factual description.")
            }
            if name == "memory_create", let body = value["body"] as? String {
                try OddotMCP.checkCleanProse(body, field: "memory_create.body")
                if DeepSeekHarness.isActive {
                    let cat = value["category"] as? String ?? ""
                    // Auto-prune empty/whitespace entries in fields to avoid opaque validation failures.
                    if let rawFields = value["fields"] as? [String: String] {
                        let cleaned = rawFields.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        value["fields"] = cleaned.isEmpty ? nil : cleaned
                        mutableArgs["fields"] = cleaned.isEmpty ? nil : cleaned
                    }
                    // Explicit field bounds check so DeepSeek gets actionable field-specific feedback.
                    if let f = value["fields"] as? [String: String] {
                        let maxIdx = ["people": 3, "life": 3, "projects": 4, "knowledge": 4, "tasks": 5][cat] ?? 5
                        for k in f.keys {
                            guard let idx = Int(k), (0...maxIdx).contains(idx) else {
                                throw Reject("fields: key \"\(k)\" out of bounds for \(cat) (valid indices 0...\(maxIdx)).")
                            }
                        }
                        if cat == "tasks" && value["due"] != nil && f["3"] != nil {
                            throw Reject("due: omit fields[\"3\"] when passing due on tasks.")
                        }
                    }
                    let maxLen = cat == "projects" ? 265 : 245
                    if body.count > maxLen {
                        throw Reject("body: Too long (\(body.count) chars, max \(maxLen) for new \(cat) card). Shorten body to 60–160 chars instead of dropping the card, and put details into fields.")
                    }
                    let newTitle = value["title"] as? String ?? ""
                    let newCombined = newTitle + " " + body
                    // Prevent creating a duplicate card whose prose repeats an existing or staged card.
                    for item in corpus where item.collection == "memory" && item.frozen != true {
                        if OddotMCP.overlapRatio(body, item.body) >= 0.24
                            || OddotMCP.overlapRatio(newCombined, item.label + " " + item.body) >= 0.26
                            || OddotMCP.containmentRatio(body, item.body) >= 0.42
                        {
                            throw Reject("body: Overlaps heavily with existing card \(item.id) (\(item.label)). Update that existing card instead of creating a duplicate.")
                        }
                    }
                    for entry in entries where entry.name == "memory_update" || entry.name == "memory_create" {
                        if let stagedBody = (entry.value["body"] ?? entry.value["appendBody"]) as? String,
                           OddotMCP.overlapRatio(body, stagedBody) >= 0.24
                            || OddotMCP.containmentRatio(body, stagedBody) >= 0.40
                        {
                            let label = (entry.value["id"] ?? entry.value["title"]) as? String ?? "staged card"
                            throw Reject("body: Repeats prose already staged on \(label). Keep one canonical home per topic.")
                        }
                    }
                    // Use the same work-task exception as first import and incremental writes.
                    var citedSources = Set<String>()
                    for row in corpus where row.collection == "event" && (evidence.contains(row.id) || (row.ref.map(evidence.contains) ?? false)) {
                        if let src = row.source { citedSources.insert(src) }
                        if let ref = row.ref, let hash = ref.firstIndex(of: "#") {
                            citedSources.insert(String(ref[..<hash]))
                        }
                    }
                    for ev in evidence {
                        if let hash = ev.firstIndex(of: "#") { citedSources.insert(String(ev[..<hash])) }
                    }
                    if OddotMCP.protectDreamCard(value, sources: Array(citedSources), deepSeekIntake: true) {
                        mutableArgs["isPrivate"] = true
                        value["isPrivate"] = true
                    }
                }
            }
            value["projectID"] = nil // Resolved by the host only after the complete batch is known.
            do { try AssistantEdits.validateCreation(name: name, args: value) } catch {
                throw Reject("\(name): verify category-specific fields, dates and nonempty text.")
            }
            let id = key(name, mutableArgs)
            entries.removeAll { $0.key == id }
            entries.append((id, name, mutableArgs))
            return [
                "status": "staged", "key": id, "pending": entries.count,
                "next": "Finish with dream_complete. Do not resubmit this entry.",
            ]
        }
        let id = key(name, args)
        entries.removeAll { $0.key == id }
        entries.append((id, name, args))
        let nextMsg = DeepSeekHarness.isActive
            ? "Finish with dream_complete (always include 2–4 concise factual moments with verified evidence IDs whenever changes were staged). Do not resubmit this entry."
            : "Finish with dream_complete. Do not resubmit this entry."
        return [
            "status": "staged", "key": id, "pending": entries.count,
            "next": nextMsg,
        ]
    }
    func combine(_ input: Object) throws -> Object {
        var result = input
        var edits = [Object]()
        var patches = [Object]()
        if let raw = input["edits"], !(raw is [Object]) {
            throw DreamInspector.Rejection("edits: expected an array of new proposals.")
        }
        if let raw = input["patches"], !(raw is [Object]) {
            throw DreamInspector.Rejection("patches: expected an array with record IDs.")
        }
        for item in entries {
            if item.name.hasSuffix("_update") {
                patches.append(item.value)
            } else {
                var args = item.value
                let refs = args.removeValue(forKey: "evidence")!
                edits.append(["tool": item.name, "arguments": args, "evidence": refs])
            }
        }
        let stagedCreateKeys = Set(entries.filter { $0.name.hasSuffix("_create") }.map(\.key))
        for row in input["edits"] as? [Object] ?? [] {
            if let n = row["tool"] as? String, let a = row["arguments"] as? Object,
                stagedCreateKeys.contains(key(n, a))
            {
                edits.removeAll {
                    ($0["tool"] as? String) == n && key(n, $0["arguments"] as? Object ?? [:]) == key(n, a)
                }
            }
            edits.append(row)
        }
        for row in input["patches"] as? [Object] ?? [] {
            if let id = row["id"] as? String, entries.contains(where: { $0.value["id"] as? String == id }) {
                patches.removeAll { $0["id"] as? String == id }
            }
            patches.append(row)
        }
        result["edits"] = edits
        if !patches.isEmpty { result["patches"] = patches }
        return result
    }
}
