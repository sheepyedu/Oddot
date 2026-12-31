import SwiftUI

extension WorkSession {
    var rejectedAttachments: [HomeAttachmentBatch.Issue] {
        get { rejectedByDraft[address] ?? [] }
        set { rejectedByDraft[address] = newValue.isEmpty ? nil : newValue }
    }

    // Failed drops, conversions and over-limit items may have no URL/token.
    // Keep these failures with the Home draft until the user acknowledges them.
    func rejectAttachment(_ message: String, name: String? = nil) {
        error = message
        guard homeEditor, rejectedAttachments.count < 32 else { return }
        rejectedAttachments.append(.init(index: nil, label: name ?? OddotLanguage.text("未添加的附件", "Unattached item"), reason: message))
    }
}

struct ChatAttachmentReview: Identifiable {
    let id = UUID()
    let valid: [URL]
    let issues: [HomeAttachmentBatch.Issue]
    let queued: Bool
    let context: Context

    struct Context: Equatable {
        let chat, address: UUID?
        let files: [URL]
        let rejected: [HomeAttachmentBatch.Issue]
        let draft: String
        let memories: [UUID]
        let agent: WorkAgent
        let model: WorkOptions
        let folder: URL?
        let workingDirectory: ChatDirectory?
        let access: HomeAccess
        let providerRevision: Int
        @MainActor init(_ app: OddotStore) {
            let input = app.chatInput
            chat = app.chatID
            address = input.address
            files = input.files
            rejected = input.rejectedAttachments
            draft = app.draft
            memories = app.chosen
            agent = input.agent
            model = input.composerOptions
            folder = input.folder
            workingDirectory = app.chatDirectoryBinding(app.chatID)
            access = app.effectiveHomeAccess
            providerRevision = app.homeProviderRevision
        }
    }
}

extension OddotStore {
    func attachmentStore(for chat: UUID) -> ChatAttachmentStore { ChatAttachmentStore(home: home, chat: chat) }
    func attachmentBatch(agent: WorkAgent, selection: WorkOptions, access: HomeAccess, promptBytes: Int,
                         interactive: Bool, queued: Bool = false, includeRejected: Bool = true,
                         prepared: PreparedChatAttachments? = nil) -> HomeAttachmentBatch? {
        let input = chatInput
        let batch = prepared?.batch.fitting(promptBytes: promptBytes, english: english) ?? HomeAttachmentBatch(files: input.files, temporary: input.temporaryFiles, agent: agent,
            fullAccess: access == .full, english: english, promptBytes: promptBytes,
            imageUnsupported: input.imageInputIssue(input.files, english: english, selection: selection) != nil,
            rejected: includeRejected ? input.rejectedAttachments : [])
        guard let first = batch.issues.first else { return batch }
        if interactive {
            if attachmentReview == nil {
                attachmentReview = ChatAttachmentReview(valid: batch.urls, issues: batch.issues,
                                                       queued: queued, context: .init(self))
            }
        } else {
            input.error = t("有 \(batch.issues.count) 个附件无法发送，已保留草稿。", "\(batch.issues.count) attachment(s) unavailable. Draft retained. ")
                + first.label + " · " + first.reason
        }
        return nil
    }

    /// Pin only the draft, current transport and permissions across the await.
    /// If any of them change, drop the prepared local files and leave the editor alone.
    func prepareAttachments(_ urls: [URL], queued: Bool, rejected: [HomeAttachmentBatch.Issue],
                            submit: @escaping @MainActor (PreparedChatAttachments) -> Void) {
        let input = chatInput
        guard input.pendingTransfers == 0 else { return }
        let before = ChatAttachmentReview.Context(self)
        let temporary = input.temporaryFiles.intersection(urls)
        let agent: WorkAgent = OddotEdition.isDeepSeek ? .claude : input.agent
        let language = english
        let imageUnsupported = input.imageInputIssue(urls, english: language) != nil
        let store = attachmentStore(for: chatID ?? input.address)
        input.pendingTransfers += 1
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                let batch = HomeAttachmentBatch(files: urls, temporary: temporary, agent: agent,
                    fullAccess: before.access == .full, english: language, promptBytes: 0,
                    imageUnsupported: imageUnsupported, rejected: rejected)
                return Result { try PreparedChatAttachments(batch: batch, agent: agent, store: queued ? nil : store) }
            }.value
            input.pendingTransfers -= 1
            guard case .success(let prepared) = result else {
                if before == .init(self) {
                    input.error = t("无法准备本机附件，请检查读取权限和磁盘空间。草稿已保留。",
                                    "Could not prepare attachments. Check access and disk space. Draft retained.")
                }
                return
            }
            if before == .init(self), input.pendingTransfers == 0, !Task.isCancelled {
                submit(prepared)
            } else {
                flash(t("草稿或会话已变化，请重新检查后发送。", "The draft or chat changed. Check it before sending."))
            }
            if prepared.staged, !desk.chats.contains(where: { $0.entries.contains { $0.id == prepared.id } }) {
                store.discard(prepared.id)
            }
        }
    }

    func submitDesktopChat(records: [MemoryRecord], queued: Bool, review: ChatAttachmentReview? = nil) {
        let input = chatInput
        guard attachmentReview == nil, input.pendingTransfers == 0 else { return }
        let urls = review?.valid ?? input.files
        if urls.isEmpty {
            if queued { enqueueHome(mainChat: true, interactiveAttachments: true) }
            else { send(records: records, mainChat: true, interactiveAttachments: true) }
            return
        }
        prepareAttachments(urls, queued: queued, rejected: review == nil ? input.rejectedAttachments : []) { [self] prepared in
            guard currentChatBusy == queued else {
                flash(t("会话状态已变化，请检查后重新提交。", "Chat status changed. Review before submitting."))
                return
            }
            // The selected IDs alone do not prove that a memory is still public,
            // unchanged, or available. Resolve against the live library again.
            let current = assistantLibrary?.records ?? []
            guard chosen.isEmpty || (assistantLibrary?.error == false &&
                    chatAttachments(in: current).count == chosen.count &&
                    chatAttachments(in: current) == chatAttachments(in: records)) else {
                flash(t("所选记忆已变化，请检查后重新发送。", "Selected memories changed. Review before sending."))
                return
            }
            if let review {
                input.files = review.valid
                input.rejectedAttachments = []
                input.error = nil
            }
            let submitted: Bool
            if queued {
                submitted = enqueueHome(mainChat: true, interactiveAttachments: review == nil, prepared: prepared)
            } else {
                send(records: current, mainChat: true, interactiveAttachments: review == nil, prepared: prepared)
                submitted = currentChatBusy
            }
            if let review {
                input.files = submitted ? review.context.files.filter { !review.valid.contains($0) } : review.context.files
                if !submitted { input.rejectedAttachments = review.context.rejected }
            }
        }
    }

    @discardableResult
    func settleAttachments(_ review: ChatAttachmentReview, records: [MemoryRecord], replacements: [URL]? = nil) -> Bool {
        // Consume once. A sheet must never submit into a new chat, scope or model.
        guard attachmentReview?.id == review.id else { return false }
        attachmentReview = nil
        let input = chatInput
        guard review.context == .init(self), input.pendingTransfers == 0, review.queued == currentChatBusy else {
            flash(t("草稿或会话已变化，请重新检查后发送。", "The draft or chat changed. Check it before sending."))
            return false
        }
        let excluded = review.context.files.filter { !review.valid.contains($0) }
        if let replacements {
            input.removeFiles(excluded)
            input.rejectedAttachments = []
            input.error = nil
            input.intake(replacements)
            return true
        }
        guard !review.valid.isEmpty else { return false }
        submitDesktopChat(records: records, queued: review.queued, review: review)
        return true
    }
}

struct ChatAttachmentReviewSheet: View {
    let review: ChatAttachmentReview
    @EnvironmentObject var app: OddotStore
    @EnvironmentObject var memory: MemoryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(app.t("请检查附件", "Check attachments"), systemImage: "exclamationmark.triangle")
                .font(.title3.bold()).foregroundStyle(Aizuri.warning)
            Text(app.t("尚未发送。可重选失败项，或只提交正常附件。未提交的文件将留在输入框。",
                       "Nothing has been sent. Replace failed items or submit only valid attachments. Skipped files stay in the composer."))
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(review.context.files.enumerated()), id: \.offset) { index, url in
                        let reason = review.issues.first { $0.index == index }?.reason
                        let name = app.chatInput.temporaryFiles.contains(url) ? app.t("粘贴图片", "Pasted image") : url.lastPathComponent
                        row("\(index + 1). " + name, reason)
                    }
                    ForEach(Array(review.context.rejected.enumerated()), id: \.offset) { _, failure in
                        row(failure.label, failure.reason)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 280)
            Divider()
            HStack {
                Button(app.t("取消", "Cancel")) { app.attachmentReview = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(app.t("重选失败项…", "Replace failed…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        app.settleAttachments(review, records: memory.records, replacements: panel.urls)
                    }
                }
                if review.valid.isEmpty {
                    Button(app.t("移除失败项", "Remove failed")) {
                        app.settleAttachments(review, records: memory.records, replacements: [])
                    }
                } else {
                    let count = review.valid.count
                    Button(review.queued ? app.t("仅排队正常的 \(count) 件", "Queue \(count) valid only")
                                         : app.t("仅发送正常的 \(count) 件", "Send \(count) valid only")) {
                        app.settleAttachments(review, records: memory.records)
                    }.buttonStyle(.borderedProminent)
                }
            }
        }.padding(22).frame(width: 520)
    }
    private func row(_ label: String, _ problem: String?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: problem == nil ? "checkmark.circle" : "xmark.circle")
                .foregroundStyle(problem == nil ? Aizuri.jade : Aizuri.danger)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: label).lineLimit(2).truncationMode(.middle)
                if let problem { Text(verbatim: problem).foregroundStyle(.secondary).font(.caption) }
            }
        }
    }
}

struct SentChatAttachments: View {
    let chatID: UUID
    let entryID: UUID
    let labels: [String]
    @EnvironmentObject var app: OddotStore
    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                HStack(spacing: 6) {
                    Button { perform(.preview, index: index) } label: {
                        Label {
                            Text(verbatim: (labels.count > 1 ? "\(index + 1). " : "") + label)
                                .lineLimit(1).truncationMode(.middle)
                        } icon: { Image(systemName: "paperclip") }
                    }.buttonStyle(.plain).foregroundStyle(app.accent)
                        .help(app.t("预览附件或重新关联原文件", "Preview attachment or relink the original"))
                        .accessibilityIdentifier("chat.attachment.\(entryID.uuidString).\(index)")
                    Menu {
                        Button(app.t("预览", "Preview"), systemImage: "eye") { perform(.preview, index: index) }
                        Button(app.t("在访达中显示", "Show in Finder"), systemImage: "folder") { perform(.reveal, index: index) }
                        Button(app.t("另存为…", "Save As…"), systemImage: "arrow.down.to.line") { perform(.save, index: index) }
                        Divider()
                        Button(app.t("重新关联…", "Relink…"), systemImage: "link") { perform(.relink, index: index) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(app.t("附件操作", "Attachment actions") + " \(index + 1)")
                }.font(.callout).padding(.vertical, 5).padding(.horizontal, 10)
                    .background(Aizuri.well, in: .rect(cornerRadius: 8))
            }
        }.frame(maxWidth: 560, alignment: .trailing)
    }

    private enum Action { case preview, reveal, save, relink }
    private func perform(_ action: Action, index: Int) {
        let store = app.attachmentStore(for: chatID)
        let label = labels[index]
        let error = app.t("无法操作附件，请检查文件位置和权限。", "Check the file location and permissions.")
        var source = try? store.resolve(entryID, index: index, label: label)
        if action == .relink || source == nil {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.message = app.t("请选择附件 \(index + 1)「\(label)」对应的原文件。重新关联仅保存在本机。",
                                  "Select the original for attachment \(index + 1), “\(label)”. The link stays on this Mac.")
            guard panel.runModal() == .OK, let url = panel.url,
                  app.desk.chats.contains(where: { $0.id == chatID && $0.entries.contains { $0.id == entryID && $0.attachments == labels } }) else { return }
            do {
                try store.relink(url, id: entryID, index: index, label: label)
                source = try store.resolve(entryID, index: index, label: label)
            } catch { app.flash(app.t("无法关联该文件。", "Could not link this file.")); return }
        }
        guard let url = source else { app.flash(error); return }
        let root = url.deletingLastPathComponent()
        let file = TranscriptFile(path: url.lastPathComponent, location: "")
        if action == .reveal || url.hasDirectoryPath {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if action == .save {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = url.lastPathComponent
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let destination = panel.url else { return }
            Task {
                do {
                    try await Task.detached {
                        guard try store.resolve(entryID, index: index, label: label) == url else {
                            throw CocoaError(.fileReadNoSuchFile)
                        }
                        try file.export(in: root, to: destination)
                    }.value
                } catch { app.flash(app.t("附件另存失败，请检查读写权限。", "Could not save. Check file permissions.")) }
            }
        } else if file.regular(in: root) == url {
            ChatPreviewWindows.shared.show(file, in: root, en: app.english)
        } else { app.flash(error) }
    }
}
