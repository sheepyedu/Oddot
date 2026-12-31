import Foundation

/// A projection of authorized text, never a second source of truth. The card is
/// the subject, so identical labels on two projects cannot share a revision.
/// New cards can use "[period] metric = value unit". Older cards may have only
/// a period in the body and the metric name in their progress field.
struct DreamProjectMetric: Hashable, Sendable {
    struct Key: Hashable, Sendable {
        let subject, period, metric: String
        // The durable subject is the receipt's project UUID. The per-pass
        // short ID must never participate in a cross-pass association.
        var link: String { DreamInputs.reference("project-metric", period + "\0" + metric) }
    }
    struct Source: Codable, Sendable {
        let keys: [String]
        let time: TimeInterval
    }
    let key: Key
    let value, unit: String

    struct Revision: Hashable, Sendable {
        let fact: DreamProjectMetric
        let evidence: String
        let previous: DreamProjectMetric?

        // Use the uniquely resolved card key across passes, even when a
        // later statement abbreviates the label or omits its period.
        var scope: Key {
            guard let old = previous?.key else { return fact.key }
            return Key(subject: fact.key.subject, period: old.period.isEmpty ? fact.key.period : old.period,
                       metric: old.metric.isEmpty ? fact.key.metric : old.metric)
        }

        func addresses(_ row: DreamProjectMetric) -> Bool {
            guard fact.matches(row) else { return false }
            // A short statement may inherit a period or metric from exactly
            // one earlier row. It cannot then reach into another period.
            if let previous, !previous.key.period.isEmpty && !row.key.period.isEmpty &&
                previous.key.period != row.key.period { return false }
            if fact.key.metric.isEmpty, let previous { return previous.matches(row) }
            return !row.key.metric.isEmpty || row.key == previous?.key
        }
    }

    // Anchor the quantity to the end of one statement. Don't accept a partial
    // decimal, dates, ranges or the numeric tail of a ticket / source ID.
    private static let quantity = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9./+\-])([+\-]?[0-9]+(?:\.[0-9]+)?)\s*([\p{L}%‰$¥€°/]{0,16})\s*\.?$"#,
        options: .caseInsensitive)
    private static let period = try! NSRegularExpression(
        pattern: #"\[([^\[\]]{1,32})\]|(?:[12][0-9]{3}年?\s*[-/]?\s*)?(?:q[1-4]|第?[一二三四1-4]季度|[01]?[0-9]月)|[12][0-9]{3}(?:[-/][01]?[0-9]|年)|[上本当下前今去](?:一)?[期年月周季]"#,
        options: .caseInsensitive)
    private static let amendment = try! NSRegularExpression(
        pattern: #"(?:更正后为|更正为|修正为|纠正为|应为|改为|corrected to|should be)\s*[:=]?\s*$"#,
        options: .caseInsensitive)
    static func statements(_ text: String) -> [String] {
        // A comma between digits is part of the number. Accept thousands
        // grouping and leave other formats unparsed instead of accepting
        // only the integral part of a locale-dependent amount.
        let grouped = text.contains(",") ? text.replacingOccurrences(
            of: #"(?<=[0-9]),(?=[0-9]{3}(?:[^0-9]|$))"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=[0-9]),(?=[0-9])"#, with: "/", options: .regularExpression) : text
        return grouped.components(separatedBy: CharacterSet(charactersIn: "。！？；;,，\n"))
    }
    private static let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":=·|"))
    private static func normalized(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping.lowercased()
    }

    /// Parse claims and card rows with the same grammar. Natural-language
    /// markers only locate a candidate. They never act as the metric label.
    static func project(_ text: String, subject: String, name: String) -> [Self] {
        project(statements(text.precomposedStringWithCompatibilityMapping), subject: subject, name: name, corrections: false)
    }
    static func project(_ parts: [String], subject: String, name: String, corrections: Bool) -> [Self] {
        let label = normalized(name)
        var facts = [Self]()
        var context = ""
        for part in parts {
            let marked = corrections && DreamCorrectionReview.Event.marked(part)
            let previous = context
            context = ""
            guard marked || part.utf8.contains(where: { (48...57).contains($0) }) else { continue }
            var clause = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty, let match = clause.range(of: label, options: .caseInsensitive) {
                let prefix = String(clause[..<match.lowerBound])
                let before = period.matches(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)).last
                    .flatMap { Range($0.range, in: prefix) }.map { String(prefix[$0]) } ?? ""
                clause = (before + " " + clause[match.upperBound...]).trimmingCharacters(in: trim)
            }
            guard let match = quantity.firstMatch(in: clause, range: NSRange(clause.startIndex..., in: clause)),
                  let number = Range(match.range(at: 1), in: clause), let suffix = Range(match.range(at: 2), in: clause),
                  clause[number].count <= 38,
                  let decimal = Decimal(string: String(clause[number]), locale: Locale(identifier: "en_US_POSIX"))
            else {
                if marked { context = normalized(String(clause.suffix(100))) }
                continue
            }
            var head = normalized(String(clause[..<number.lowerBound])).trimmingCharacters(in: trim)
            if let end = amendment.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
               let marker = Range(end.range, in: head) {
                head = String(head[..<marker.lowerBound]).trimmingCharacters(in: trim)
                if !previous.isEmpty && head.range(of: period.pattern, options: .regularExpression) == nil {
                    head = previous
                }
            } else if corrections && !marked { continue }
            var when = ""
            if let found = period.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
               let range = Range(found.range, in: head) {
                when = String(head[range]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    .filter { !$0.isWhitespace }
                head.removeSubrange(range)
            }
            let metric = head.replacingOccurrences(of: #"^(?:更正|勘误|补件|correction)\s*[:=]?\s*"#,
                with: "", options: .regularExpression).trimmingCharacters(in: trim)
            let unit = String(clause[suffix])
            guard (!metric.isEmpty || !when.isEmpty), metric.count <= 64,
                  metric.last != "-", !["年", "月", "日", "号"].contains(unit) else { continue }
            let key = Key(subject: subject, period: when, metric: metric)
            facts.append(Self(key: key, value: NSDecimalNumber(decimal: decimal).stringValue, unit: unit))
        }
        return facts
    }

    /// Old cards sometimes split a single fact across two locations. A
    /// partial key can only narrow an explicit scope, never change it.
    private func matches(_ candidate: Self) -> Bool {
        let a = key, b = candidate.key
        guard a.subject == b.subject, a.period.isEmpty || b.period.isEmpty || a.period == b.period else { return false }
        if a.metric == b.metric && !a.metric.isEmpty { return true }
        if a.metric.isEmpty || b.metric.isEmpty { return !a.period.isEmpty && a.period == b.period }
        return a.metric == b.metric + "数" || b.metric == a.metric + "数"
    }

    static func revisions(_ claims: [Self], evidence: String, card: DreamRow) -> [Revision]? {
        guard !claims.isEmpty else { return [] }
        let old = project(card.projectBody ?? card.body, subject: card.id, name: card.label)
        var result = [Revision]()
        for fact in claims {
            let candidates = Set(old.filter { fact.matches($0) })
            let exact = candidates.filter { $0.key == fact.key }
            let eligible = exact.isEmpty ? candidates : exact
            guard eligible.count <= 1 else { return nil }
            let prior = eligible.first
            if let prior, prior.key.metric.isEmpty, !fact.key.metric.isEmpty {
                let fields = (card.projectFields ?? [:]).values.flatMap {
                    project($0, subject: card.id, name: card.label)
                }
                guard fields.isEmpty || fields.contains(where: {
                    !$0.key.metric.isEmpty && fact.matches($0) && $0.value == prior.value
                }) else { return nil }
            }
            let revision = Revision(fact: fact, evidence: evidence, previous: prior)
            if result.contains(revision) { continue }
            guard !result.contains(where: { $0.fact.key == fact.key || (prior != nil && $0.previous == prior) }) else { return nil }
            result.append(revision)
        }
        return result
    }

    /// Verify all revisions for one card together. Comparisons are local to a
    /// period/metric, not a bag of numbers shared across the card and fields.
    static func coherent(_ revisions: [Revision], card: DreamRow, body: String, fields: [String: String],
                         soleEvidence: [String]?) -> Bool {
        func rows(_ text: String) -> [Self] { project(text, subject: card.id, name: card.label) }
        let before = rows(card.projectBody ?? card.body)
        let after = Set(rows(body))
        let visible = Set(rows(String(body.prefix(240))))
        func valid(_ row: Self, _ revision: Revision, previous: Self?) -> Bool {
            let claim = revision.fact
            guard row.value == claim.value else { return false }
            let unit = claim.unit.isEmpty ? previous?.unit ?? "" : claim.unit
            return row.unit == unit || (row.unit.isEmpty && previous?.unit == "" && previous?.key.metric.isEmpty == true)
        }
        for revision in revisions {
            let matches = after.filter(revision.addresses)
            // The next pass must be able to reconstruct the same evidence key.
            // A shorter incoming claim must never erase the card's period or rename its metric.
            let scope = revision.scope
            guard matches.allSatisfy({ valid($0, revision, previous: revision.previous) }),
                  matches.contains(where: { row in
                      guard visible.contains(row), row.key.period == scope.period else { return false }
                      return row.key == scope || (row.key.metric.isEmpty && row.key == revision.previous?.key)
                  }) else { return false }
        }
        for old in before where !revisions.contains(where: { $0.previous == old }) {
            guard after.contains(old) else { return false }
        }
        let previousFields = card.projectFields ?? [:]
        // Only when the patch cites the correction alone can we rule out a
        // newly introduced amount absent from both the old card and its source.
        // Dates, reference numbers and unscoped prose are not metric claims.
        var additions = after.subtracting(before)
        for field in Set(previousFields.keys).union(fields.keys) {
            let current = Set(rows(fields[field] ?? ""))
            let prior = rows(previousFields[field] ?? "")
            // An unlabelled period in a progress field can describe a
            // different baseline. Only a unique prior value can locate it.
            let elsewhere = Set(prior.filter { old in
                guard old.key.period.isEmpty else { return false }
                let same = before.filter { old.matches($0) && $0.value == old.value && $0.unit == old.unit }
                return same.count == 1 && !revisions.contains { $0.addresses(same[0]) }
            })
            additions.formUnion(current.subtracting(prior))
            for row in current.subtracting(elsewhere) {
                for update in revisions where update.addresses(row) {
                    let old = prior.first { $0.key == row.key }
                    guard valid(row, update, previous: old ?? update.previous) ||
                        (row.unit.isEmpty && old?.unit == "" && row.value == update.fact.value) else { return false }
                }
            }
            for old in prior {
                let updates = elsewhere.contains(old) ? [] : revisions.filter { $0.addresses(old) }
                if updates.isEmpty {
                    guard current.contains(old) else { return false }
                } else {
                    guard updates.count == 1, let update = updates.first,
                          current.contains(where: { $0.key == old.key || $0.key == update.fact.key })
                    else { return false }
                }
            }
        }
        if let soleEvidence, !revisions.isEmpty {
            let extra = additions.filter { row in
                !row.key.metric.isEmpty && (!row.key.period.isEmpty || !row.unit.isEmpty) &&
                    !revisions.contains(where: { $0.addresses(row) })
            }
            if !extra.isEmpty {
                let sources = soleEvidence + [card.projectBody ?? card.body] + Array(previousFields.values)
                let known = Set(sources.flatMap(rows))
                guard extra.isSubset(of: known) else { return false }
            }
        }
        return true
    }
}
