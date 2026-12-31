import Foundation

/// Only opaque identifiers, revisions and bounded reason codes belong in the ledger.
/// Resolve text from the authorized snapshot each time, including after relaunch.
struct DreamCorrectionReceipt: Codable, Sendable {
    enum Result: String, Codable { case updated, consistent, retained, pending }
    let ref, source, signature: String
    let revision: Int?
    let projectID: UUID
    let cardVersion: String
    let result: Result
    let reason: String
    var attempts: Int
    var key: String { ref + "/" + projectID.uuidString }
}

extension DreamHistory {
    func hasPendingCorrection(for project: UUID) -> Bool {
        pendingCorrections?.values.contains { $0.projectID == project && currentCorrection($0) } == true
    }

    private func currentCorrection(_ item: DreamCorrectionReceipt) -> Bool {
        seen[item.ref]?.signature == item.signature && seen[item.ref]?.revision == item.revision
    }

    // At most one automatic follow-up per unchanged version. Manual runs may
    // revisit an exhausted item. Neither the scheduler nor seen is reset.
    func correctionRefs(manual: Bool) -> Set<String> {
        let eligible = (pendingCorrections ?? [:]).values.filter {
            (manual || ($0.attempts < 2 && $0.reason != "review_limit")) &&
                heldRefs?.contains($0.ref) != true && currentCorrection($0)
        }
        // Rotate unresolved manual work instead of repeatedly selecting the same page.
        let page = eligible.sorted { ($0.attempts, $0.ref) < ($1.attempts, $1.ref) }
        return Set(page.prefix(DreamCorrectionReview.limit).map(\.ref))
    }
}

/// A marker is a reason to inspect evidence, never authority to change a number.
/// Both the MCP subprocess and the app apply the same checks to the final, combined edits.
struct DreamCorrectionReview {
    typealias Object = [String: Any]
    typealias Rejection = DreamInspector.Rejection
    typealias Result = DreamCorrectionReceipt.Result

    struct Event: Sendable {
        let id, ref, text: String
        let date: Date
        let gap: Bool
        var withdrawn: Bool {
            text.range(of: #"已撤回|撤销(?:此|本次)?更正|作废|\bwithdrawn\b"#, options: [.regularExpression,.caseInsensitive]) != nil
        }
        private static let marker = try! NSRegularExpression(
            pattern: #"更正|勘误|补件|纠正为|修正为|应改为|应为\s*\d|撤回.{0,15}(?:修订|补充)|\b(?:correction|corrected to|erratum|amendment)\b"#,
            options: .caseInsensitive)
        static func marked(_ value: String) -> Bool {
            marker.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
        }
    }

    struct Target {
        let event: Event
        let card: DreamRow
        let unchanged, ambiguous: Bool
        let value: String?
        var prior: Set<String> { Set(card.citations ?? []).subtracting([event.ref]) }
        var missing: Bool { (card.evidenceCount ?? 0) > 0 && (card.citations ?? []).isEmpty }
        var outdated: Bool { (card.latestEvidence ?? .distantPast).timeIntervalSince(event.date) > 0.001 }
        func matches(_ id: String) -> Bool { id == event.id || id == event.ref }
    }
    struct Decision {
        let target: Target
        let result: Result
        let reason: String
    }
    static let limit = 48
    let targets: [Target]
    let events: [Event]
    var required: Set<String> { Set(targets.prefix(Self.limit).map { $0.card.id }) }
    var hints: [String] {
        targets.prefix(Self.limit).map { item in
            let state = item.unchanged ? "unchanged" : item.ambiguous ? "ambiguous" :
                item.missing || item.event.gap ? "missing" : "check"
            return "\(item.event.id)/\(item.card.id)/\(state)"
        }
    }

    init(events: [Event] = [], corpus: [DreamRow] = []) {
        let projects = corpus.filter { $0.collection == "memory" && $0.source == "projects" }
        var found = [Target]()
        for event in events {
            let text = event.text.precomposedStringWithCompatibilityMapping.lowercased()
            let clauses = text.components(separatedBy: CharacterSet(charactersIn: "。！？；;\n"))
            var named = [String: [DreamRow]]()
            for project in projects {
                let names = ([project.label] + (project.aliases ?? [])).map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping.lowercased()
                }
                if let name = names.filter({ $0.count >= 2 && text.range(of: $0, options: .literal) != nil }).max(by: { $0.count < $1.count }) {
                    named[name, default: []].append(project)
                }
            }
            // Avoid a substring matching two projects when only the longer name occurs.
            for name in Array(named.keys) {
                if named.keys.contains(where: { other in
                    other != name && other.contains(name) && !text.replacingOccurrences(of: other, with: "").contains(name)
                }) { named[name] = nil }
            }
            // A revised source may omit the name carried by the original.
            if named.isEmpty { named[""] = projects.filter { $0.citations?.contains(event.ref) == true } }
            let uncertain = event.withdrawn || text.range(of: #"不应|不要改|不得改|尚未核实|并非|不正确|待核实|\b(?:not|unverified)\b"#, options: .regularExpression) != nil
            for (name, matching) in named.sorted(by: { $0.key < $1.key }) {
                let local = name.isEmpty ? clauses : clauses.filter { $0.contains(name) }
                let unchanged = !name.isEmpty && local.allSatisfy {
                    $0.range(of: #"不变|未变|不作调整|无需修改|保持原|\bunchanged\b"#, options: .regularExpression) != nil
                        && !Event.marked($0)
                }
                let relevant = named.count == 1 ? text : clauses.filter { clause in
                    !named.keys.contains { $0 != name && clause.contains($0) }
                }.joined(separator: "\n")
                let values = Self.numbers(in: relevant, corrected: true)
                // A mention in a different sentence is not a correction target.
                let direct = local.contains { Event.marked($0.replacingOccurrences(of: "补件", with: "")) }
                guard name.isEmpty || unchanged || direct || !values.isEmpty ||
                    local.contains(where: { Event.marked($0) && $0.contains(where: \.isNumber) }) else { continue }
                for card in matching {
                    found.append(Target(event: event, card: card, unchanged: unchanged,
                        ambiguous: uncertain || matching.count > 1 || values.count > 1, value: values.count == 1 ? values.first : nil))
                }
            }
        }
        targets = found.sorted { ($0.event.date, $0.event.ref, $0.card.id) > ($1.event.date, $1.event.ref, $1.card.id) }
        let refs = Set(targets.prefix(Self.limit).map { $0.event.ref })
        self.events = events.filter { refs.contains($0.ref) }
    }

    private static func numbers(in text: String, corrected: Bool = false) -> Set<String> {
        let prefix = corrected ? #"(?:应为|改为|修正为|更正为|更正后为|corrected to|should be)\s*[:：]?\s*"# : #"(?<![a-zA-Z0-9.\-])"#
        let regex = try! NSRegularExpression(pattern: prefix + #"([0-9]+(?:\.[0-9]+)?)(?![a-zA-Z0-9]|\s*[年月日号]|[/\-][0-9])"#, options: .caseInsensitive)
        return Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        })
    }

    // Only check explicit numeric assertions. Preserve historical baselines,
    // unrelated fields and source IDs. Never infer which value to write.
    static func coherent(_ target: Target, body: String, fields: [String: String]) -> Bool {
        let old = target.card.projectBody ?? target.card.body
        let before = numbers(in: old)
        let after = numbers(in: body)
        let removed = before.subtracting(after)
        if let value = target.value {
            let visible = String(body.prefix(240))
            let values = numbers(in: visible)
            guard values.contains(value) else { return false }
            if values.count > 1 {
                // Never validate a change to one metric using another metric's value.
                // When several figures occur, require a matching local label.
                let clauses = visible.components(separatedBy: CharacterSet(charactersIn: "。；;，,\n"))
                guard clauses.contains(where: { clause in
                    guard numbers(in: clause) == [value] else { return false }
                    let key = MemoryMatch.Key(clause.replacingOccurrences(of: target.card.label, with: ""))
                    return key.pairs.union(key.words).contains {
                        $0.contains(where: \.isLetter) && target.event.text.localizedCaseInsensitiveContains($0)
                    }
                }) else { return false }
            }
        }
        for (key, prior) in target.card.projectFields ?? [:] {
            let original = numbers(in: prior)
            let shared = original.intersection(removed)
            let current = numbers(in: fields[key] ?? "")
            if !shared.isDisjoint(with: current) { return false }
            // The body may already be correct while an explicit metric in
            // the progress field is still stale. Compare only matching facts.
            if let value = target.value, !original.isEmpty {
                let metric = MemoryMatch.Key(prior).pairs.filter { target.event.text.contains($0) }
                if !shared.isEmpty || metric.count >= 2 {
                    guard current.contains(value), original.subtracting([value]).intersection(current)
                        .subtracting(after).isEmpty else { return false }
                }
            }
        }
        return true
    }

    static let pendingReasons = ["missing_evidence", "conflict", "ambiguous", "different_scope", "insufficient_context"]
    static let reasons = ["already_matches", "explicitly_unchanged", "newer_evidence", "withdrawn"] + pendingReasons
    func evaluate(_ args: Object, audit: DreamAudit?, requireDisposition: Bool) throws -> [Decision] {
        let reviews = args["correctionReview"] as? [Object] ?? []
        if let audit {
            let read = Set(audit.readEvents)
            if let event = events.first(where: { !read.contains($0.ref) }) {
                throw Rejection("Read correction \(event.id) completely via evidence_get before submitting.")
            }
            for target in targets.prefix(Self.limit) {
                guard audit.inspectedCards?.contains(target.card.id) == true,
                      audit.versions?[target.card.id] == DreamInspector.cardVersion(target.card) else {
                    throw Rejection("Read project \(target.card.id) in full with memory_lookup.")
                }
                if !target.prior.isEmpty, target.prior.isDisjoint(with: read) {
                    throw Rejection("Read original evidence for \(target.card.id) with evidence_get: \(target.prior.sorted().prefix(2)).")
                }
            }
        }
        if targets.isEmpty && reviews.isEmpty { return [] }
        var decisions = [Decision]()
        var consumed = 0
        let patches = Dictionary(grouping: args["patches"] as? [Object] ?? []) { $0["id"] as? String ?? "" }
        let grouped = Dictionary(grouping: targets) { $0.card.id }
        let merges = args["merges"] as? [Object] ?? []
        let deletions = args["deletions"] as? [Object] ?? []
        let creates = (args["edits"] as? [Object] ?? []).compactMap { $0["arguments"] as? Object }
            .filter { $0["category"] as? String == "projects" }.compactMap { $0["title"] as? String }
        let visible = required
        for (position, target) in targets.enumerated() {
            let id = target.card.id
            let hint = "\(target.event.id)/\(id)"
            guard !creates.contains(where: { MemoryMatch.Key($0).score(MemoryMatch.Key(target.card.label)) >= 75 }),
                  !merges.contains(where: { $0["keep"] as? String == id || ($0["from"] as? [String])?.contains(id) == true }),
                  !deletions.contains(where: { $0["id"] as? String == id }) else {
                throw Rejection("Resolve \(hint) on the original project before merging or deleting.")
            }
            if position >= Self.limit {
                guard visible.contains(id) || patches[id] == nil else {
                    throw Rejection("Leave deferred correction project \(id) unchanged for this pass.")
                }
                decisions.append(Decision(target: target, result: .pending, reason: "review_limit"))
                continue
            }
            let matches = reviews.filter { $0["id"] as? String == id && target.matches($0["event"] as? String ?? "") }
            let edits = patches[id] ?? []
            let refs = edits.first?["evidence"] as? [String] ?? []
            let newer = grouped[id]?.contains { other in
                other.event.date > target.event.date && !other.unchanged && refs.contains(where: other.matches)
            } == true
            let blocked = target.ambiguous || target.missing || target.event.gap || target.card.frozen == true
            if newer && matches.isEmpty {
                decisions.append(Decision(target: target, result: .pending, reason: "conflict"))
            } else if !edits.isEmpty && !newer {
                guard edits.count == 1, matches.isEmpty, let patch = edits.first, !blocked, !target.unchanged, !target.outdated,
                      refs.contains(where: target.matches),
                      let body = patch["body"] as? String, patch["appendBody"] == nil,
                      !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      body != (target.card.projectBody ?? target.card.body),
                      Self.coherent(target, body: body, fields: (target.card.projectFields ?? [:]).merging(
                        patch["fields"] as? [String: String] ?? [:], uniquingKeysWith: { _, new in new })) else {
                    throw Rejection("Check \(hint). Use one evidenced replacement body with the corrected fact near the start and synchronize affected fields. For unchanged, ambiguous or missing evidence discard the patch and use correctionReview.")
                }
                decisions.append(Decision(target: target, result: .updated, reason: "evidenced_update"))
            } else if let review = matches.first {
                consumed += 1
                guard matches.count == 1, let reason = review["reason"] as? String, Self.reasons.contains(reason),
                      let result = Result(rawValue: review["result"] as? String ?? "") else {
                    throw Rejection("Supply one correctionReview with a reason code for \(hint).")
                }
                let valid: Bool
                switch result {
                case .updated: valid = false
                case .pending: valid = Self.pendingReasons.contains(reason)
                case .retained: valid = !target.event.gap && (reason == "withdrawn" && target.event.withdrawn ||
                    reason == "explicitly_unchanged" && target.unchanged ||
                    (!blocked && reason == "newer_evidence" && (newer || target.outdated && !target.prior.isEmpty)))
                case .consistent:
                    if blocked || target.value == nil || newer || !Self.coherent(target,
                        body: target.card.projectBody ?? target.card.body, fields: target.card.projectFields ?? [:]) {
                        decisions.append(Decision(target: target, result: .pending, reason: "insufficient_context"))
                        continue
                    }
                    valid = reason == "already_matches"
                }
                guard valid else { throw Rejection("Unsupported disposition for \(hint). Use pending if uncertain.") }
                decisions.append(Decision(target: target, result: result, reason: reason))
            } else if target.unchanged && !target.event.gap {
                decisions.append(Decision(target: target, result: .retained, reason: "explicitly_unchanged"))
            } else if !requireDisposition {
                decisions.append(Decision(target: target, result: .pending, reason: "no_disposition"))
            } else {
                throw Rejection("Resolve \(hint) with a verified body patch or correctionReview [{event,id,result,reason}]. If unsure use pending with reason insufficient_context.")
            }
        }
        guard consumed == reviews.count else { throw Rejection("Unknown or duplicate correctionReview.") }
        return decisions
    }
}

extension DreamPass {
    /// Validate readback *inside* the transaction. A skipped, stale, truncated or
    /// redirected patch may not masquerade as a completed correction.
    func recordCorrections(_ draft: Draft, receipt: inout DreamEntry, current: inout DreamHistory) throws {
        guard let index = deltaIndex, receipt.held == nil else { return }
        // A removed or renamed card can disappear from the next set of targets.
        // Count delivery even in that case, so an orphan never causes a retry loop.
        for (key, item) in current.pendingCorrections ?? [:] where index.deltaRefs.contains(item.ref) {
            if index.row(item.ref).map(current.isNew) != false { current.pendingCorrections?[key] = nil }
            else { current.pendingCorrections?[key]?.attempts += 1 }
        }
        guard !draft.corrections.isEmpty else { return }
        let live = Dictionary(uniqueKeysWithValues: library.allRecords.map { ($0.id, $0) })
        var pending = current.pendingCorrections ?? [:]
        var receipts = [DreamCorrectionReceipt]()
        let changed = Set(draft.corrections.filter { $0.result == .updated }.map { $0.target.card.id })
        for decision in draft.corrections {
            let target = decision.target
            guard let original = records[target.card.id], let project = live[original.id],
                  let event = index.row(target.event.ref), !current.held(event),
                  current.seen[event.ref]?.signature == history.seen[event.ref]?.signature,
                  current.seen[event.ref]?.revision == history.seen[event.ref]?.revision else {
                throw DreamInputSnapshot.Changed()
            }
            let stamp = current.stamp(for: event)
            let attempts = pending[event.ref + "/" + original.id.uuidString]?.attempts ?? 1
            if decision.result == .updated {
                guard receipt.updated.contains(original.id.uuidString), project.evidenceIDs.contains(event.ref),
                      Set(original.evidenceIDs).isSubset(of: project.evidenceIDs),
                      project.body != original.body, DreamCorrectionReview.coherent(target, body: project.body, fields: project.fields)
                else { throw DreamCompletion.Problem.invalid_receipt }
            } else if !changed.contains(target.card.id), project.body != original.body || project.fields != original.fields {
                throw DreamCompletion.Problem.invalid_receipt
            }
            let record = DreamCorrectionReceipt(ref: event.ref, source: event.source, signature: stamp.signature,
                revision: stamp.revision, projectID: original.id, cardVersion: DreamInspector.cardVersion(target.card),
                result: decision.result, reason: decision.reason, attempts: attempts)
            receipts.append(record)
            pending[record.key] = record.result == .pending ? record : nil
        }
        current.pendingCorrections = pending.isEmpty ? nil : pending
        receipt.corrections = receipts
        let count = receipts.filter { $0.result == .pending }.count
        if count > 0 {
            receipt.summary = app.t("有 \(count) 项更正待核验。", "\(count) corrections need verification. ") + receipt.summary
        }
    }
}
