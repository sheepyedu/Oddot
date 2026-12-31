import AppKit

/// Synthetic, local-only fixtures. No real provider, microphone or document picker.
@MainActor enum Build10AttachmentChecks {
    enum Failure: Error { case check(String) }
    static func check(_ value: Bool, _ label: String) throws {
        if !value { throw Failure.check(label) }
    }
    static func run(_ root: URL) async throws {
        let fm = FileManager.default
        let base = root.appendingPathComponent(UUID().uuidString, isDirectory: true).resolvingSymlinksInPath()
        let home = base.appendingPathComponent("desktop")
        defer { try? fm.removeItem(at: base) }
        func file(_ name: String, _ data: Data) throws -> URL {
            let url = base.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            return url
        }
        let a = try file("LOCAL_ONLY_A/report.csv", Data("A,11".utf8))
        let b = try file("LOCAL_ONLY_B/report.csv", Data("B,22".utf8))
        let blank = try file("blank.txt", Data(" \n\t\u{3000}".utf8))
        let empty = try file("empty.txt", Data())
        let nul = try file("nul.csv", Data("private_marker\0garbage".utf8))
        let invalid = try file("broken.md", Data([255, 255]))
        let missing = base.appendingPathComponent("gone.txt")
        let large = try file("large.txt", Data(repeating: 65, count: WorkFiles.textLimit + 1))
        let broken = try file("broken.png", Data("not a PNG".utf8))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 3, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bitmap.representation(using: .png, properties: [:])!
        let pasted = try file("local-tmp.png", png)
        func batch(_ urls: [URL], full: Bool = false, agent: WorkAgent = .codex) -> HomeAttachmentBatch {
            HomeAttachmentBatch(files: urls, temporary: [pasted], agent: agent,
                fullAccess: full, english: true, promptBytes: 40)
        }
        let mixed = batch([blank, a, empty, nul, invalid, missing, b, large, broken, a])
        try check(mixed.issues.count == 8 && mixed.urls == [a,b], "retain valid files independently")
        try check(mixed.issues.map(\.index) == [0,2,3,4,5,7,8,9], "per-item positions")
        try check(mixed.suffix.contains("A,11") && mixed.suffix.contains("B,22")
            && !mixed.suffix.contains("LOCAL_ONLY") && !mixed.suffix.contains("private_marker"), "bounded inline data")
        try check(!batch([a,b]).fitting(promptBytes: 511_999, english: false).issues.isEmpty, "combined prompt size")
        try check(batch([large, a.deletingLastPathComponent()], full: true).issues.isEmpty,
                  "existing full-access references")
        let oversize = try file("oversize.png", Data(repeating: 42, count: 5_000_001))
        try check(batch([oversize, b], agent: .claude).urls == [b], "per-provider image cap")
        let app = OddotStore(dataFolder: home)
        let valid = batch([a,b,pasted])
        let labels = valid.accepted.map(\.label)
        try check(valid.issues.isEmpty && labels == ["report.csv","report.csv","Pasted image"], "independent labels")
        let entry = Entry(user: true, text: "fixture", attachments: labels)
        let legacy = Entry(user: true, text: "legacy", attachments: ["report.csv"])
        let chat = ChatLog(entries: [entry,legacy], archivedAt: Date())
        try app.attachmentStore(for: chat.id).save(valid, for: entry.id)
        app.desk.chats = [chat]
        try fm.removeItem(at: pasted)
        let reopened = OddotStore(dataFolder: home)
        let store = reopened.attachmentStore(for: chat.id)
        try check(reopened.desk.chats.first?.entries.first?.attachments == labels, "archived relaunch")
        let serialized = String(decoding: try Data(contentsOf: home.appendingPathComponent("desk-v1.json")), as: UTF8.self)
        try check(!serialized.contains("LOCAL_ONLY") && !serialized.contains("bookmark")
            && !serialized.contains("local-tmp") && !serialized.contains("A,11"), "no local references in shared desk")
        let history = try HomeChat(access: .selected, sources: [], directory: base).prompt(
            question: "fixture", history: chat.entries, attachments: [], english: false)
        try check(!history.contains("LOCAL_ONLY") && !history.contains("report.csv") && !history.contains("bookmark"),
                  "no replay of attachment capabilities")
        let resolvedA = try store.resolve(entry.id, index: 0, label: labels[0])
        let resolvedB = try store.resolve(entry.id, index: 1, label: labels[1])
        let cached = try store.resolve(entry.id, index: 2, label: labels[2])
        try check(resolvedA == a && resolvedB == b && cached != pasted, "same-name URLs remain distinct")
        try check(try Data(contentsOf: cached) == png, "pasted image survives cleanup")
        try check(try fm.attributesOfItem(atPath: cached.path)[.posixPermissions] as? Int == 0o600, "private cached image")
        try check(try fm.attributesOfItem(atPath: cached.deletingLastPathComponent().path)[.posixPermissions] as? Int == 0o700,
                  "private per-message folder")
        let source = TranscriptFile(path: resolvedB.lastPathComponent, location: "")
        let preview = try await DocumentWindow.load(file: source, root: resolvedB.deletingLastPathComponent(),
                                                    remote: nil, page: 0, previous: nil)
        try check(preview.text == "B,22", "preview selected CSV")
        let export = base.appendingPathComponent("export.csv")
        try source.export(in: resolvedB.deletingLastPathComponent(), to: export)
        try check(try Data(contentsOf: export) == Data("B,22".utf8), "save as selected CSV")
        try check((try? store.resolve(legacy.id, index: 0, label: labels[0])) == nil, "never guess a legacy file")
        try store.relink(b, id: legacy.id, index: 0, label: labels[0])
        try check(try store.resolve(legacy.id, index: 0, label: labels[0]) == b, "explicit legacy relink")
        let replaced = batch([a])
        try fm.removeItem(at: a)
        try Data("unrelated".utf8).write(to: a)
        do {
            try store.save(replaced, for: UUID())
            throw Failure.check("post-preflight file substitution")
        } catch is CocoaError {}
        try check((try? store.resolve(entry.id, index: 0, label: labels[0])) == nil, "reject a different file at the old path")
        try store.relink(export, id: entry.id, index: 0, label: labels[0])
        try check(try store.resolve(entry.id, index: 1, label: labels[1]) == b, "relink affects one ordinal only")
        let forkID = UUID()
        let forkStore = reopened.attachmentStore(for: forkID)
        try check((try? forkStore.resolve(legacy.id, index: 0, label: labels[0])) == nil, "duplicate legacy entry UUIDs isolated")
        let fork = ChatLog(id: forkID, entries: reopened.forkEntries(chat.entries, from: chat.id, to: forkID))
        reopened.desk.chats.append(fork)
        reopened.removeChat(chat.id)
        try check(!fm.fileExists(atPath: cached.path) && fm.fileExists(atPath: b.path), "cleanup leaves originals")
        let copy = try forkStore.resolve(fork.entries[0].id, index: 2, label: labels[2])
        try check(try Data(contentsOf: copy) == png, "fork independent from deletion")
        print("PASS J37 same-name CSV relaunch, preview, export, stale and legacy relinking, pasted cache, privacy and fork")

        let input = reopened.chatInput
        reopened.openChat(fork.id)
        reopened.homeAccess = .selected
        reopened.draft = "review"
        input.files = [b,nul]
        func review(_ interactive: Bool, queued: Bool = false) -> ChatAttachmentReview? {
            _ = reopened.attachmentBatch(agent: input.agent, selection: input.composerOptions, access: .selected,
                promptBytes: 10, interactive: interactive, queued: queued)
            return reopened.attachmentReview
        }
        try check(review(false) == nil && input.error != nil && input.files == [b,nul] && reopened.draft == "review",
                  "noninteractive rejection retains all input")
        guard let first = review(true) else { throw Failure.check("interactive review") }
        try check(review(true)?.id == first.id && first.valid == [b], "single pending confirmation")
        reopened.attachmentReview = nil
        try check(!reopened.settleAttachments(first, records: []) && input.files == [b,nul], "cancel does not submit")
        guard let changed = review(true) else { throw Failure.check("new confirmation") }
        reopened.draft += " updated"
        try check(!reopened.settleAttachments(changed, records: []) && input.files == [b,nul], "stale draft rejection")
        guard let replace = review(true) else { throw Failure.check("replace confirmation") }
        try check(reopened.settleAttachments(replace, records: [], replacements: [export]) && input.files == [b,export],
                  "replace only failed files without submitting")
        try check(!reopened.settleAttachments(replace, records: [], replacements: [a]), "consume only once")
        input.rejectAttachment("Drop unavailable", name: "failed.heic")
        try check(review(true)?.issues.last?.label == "failed.heic", "pre-token failures require acknowledgement")
        reopened.attachmentReview = nil
        input.rejectedAttachments = []
        var ran = false
        reopened.prepareAttachments([b,export], queued: false, rejected: []) { _ in ran = true }
        reopened.draft = "changed while reading"
        for _ in 0..<200 where input.pendingTransfers > 0 { try await Task.sleep(for: .milliseconds(10)) }
        try check(!ran && input.pendingTransfers == 0 && input.files == [b,export] && reopened.pending == nil,
                  "no submission when draft changed during background checks")
        if !OddotEdition.isDeepSeek {
            reopened.pending = fork.id
            input.files = [b,nul,export]
            guard let subset = review(true, queued: true) else { throw Failure.check("queue review") }
            try check(reopened.settleAttachments(subset, records: []), "explicit subset choice")
            try check(!reopened.settleAttachments(subset, records: []), "ignore repeated confirmation")
            for _ in 0..<200 where input.pendingTransfers > 0 { try await Task.sleep(for: .milliseconds(10)) }
            try check(reopened.upNext.count == 1 && reopened.upNext.first?.files == [b,export] && input.files == [nul],
                      "only good attachments queued, others retained")
            let voice = HomeChat(access: .selected, sources: [], directory: base)
            try check(voice.files == nil && input.files == [nul], "voice does not inherit draft files")
            reopened.pending = nil
        }
        print("PASS J05 blank, NUL, corrupt, missing, limits, duplicate, cancel, replace, noninteractive and retained draft")
    }
}
