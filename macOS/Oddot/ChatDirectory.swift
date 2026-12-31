import Foundation

/// Stored only with the local desk. This records identity, not an access grant.
/// Never follow a moved project to a different name or trust a replacement
/// created at the old path. Both cases require an explicit new selection.
struct ChatDirectory: Codable, Equatable, Sendable {
    private struct Identity: Codable, Equatable, Sendable {
        let device: dev_t
        let node: ino_t
        let birth: Int
        let nanos: Int

        init?(_ path: String) {
            var value = stat()
            guard lstat(path, &value) == 0, value.st_mode & S_IFMT == S_IFDIR else { return nil }
            device = value.st_dev
            node = value.st_ino
            birth = value.st_birthtimespec.tv_sec
            nanos = value.st_birthtimespec.tv_nsec
        }
    }

    let url: URL
    private let identity: Identity?
    // Only an application-owned Workspace can be pending first creation.
    private let pending: Bool

    static func local(_ url: URL) -> Self? {
        guard url.isFileURL, url.host?.isEmpty != false, !url.path.utf8.contains(0),
              url.path.hasPrefix("/"), url.query == nil, url.fragment == nil else { return nil }
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let id = Identity(canonical.path), access(canonical.path, X_OK) == 0 else { return nil }
        return Self(url: canonical, identity: id, pending: false)
    }

    static func workspace(_ url: URL) -> Self {
        let root = url.standardizedFileURL
        // A symlink replacing the built-in Workspace must not redirect a new chat.
        if Identity(root.path) != nil, let pinned = local(root) { return pinned }
        var info = stat()
        let missing = lstat(root.path, &info) != 0 && errno == ENOENT
        return Self(url: root, identity: nil, pending: missing && root.lastPathComponent == "Workspace")
    }

    func resolve() -> URL? {
        guard url.isFileURL, url.host?.isEmpty != false, url.path.hasPrefix("/"),
              !url.path.utf8.contains(0) else { return nil }
        if let identity {
            guard Identity(url.path) == identity, access(url.path, X_OK) == 0 else { return nil }
            return url
        }
        guard pending, url.lastPathComponent == "Workspace" else { return nil }
        var info = stat()
        if lstat(url.path, &info) != 0 { return errno == ENOENT ? url : nil }
        return info.st_mode & S_IFMT == S_IFDIR && access(url.path, X_OK) == 0 ? url : nil
    }

    /// Only the trusted default supplied by the host may be created. An
    /// existing explicit selection must always pass the original identity check.
    func prepared(defaultRoot: URL) -> Self? {
        guard let directory = resolve() else { return nil }
        guard pending else { return self }
        guard directory.standardizedFileURL.path == defaultRoot.standardizedFileURL.path else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        guard resolve() != nil else { return nil }
        return Self.local(directory)
    }
}

extension OddotStore {
    var defaultChatDirectory: URL {
        home.deletingLastPathComponent().appendingPathComponent("Workspace", isDirectory: true)
    }

    /// A nil ID means the unsent landing composer. A missing named conversation
    /// is never a reason to use the visible chat's working directory.
    func chatDirectoryBinding(_ id: UUID?) -> ChatDirectory? {
        if let id, let log = desk.chats.first(where: { $0.id == id }) {
            return log.workingDirectory ?? .workspace(defaultChatDirectory)
        }
        guard id == nil || (chatID == nil && id == chatInput.address) else { return nil }
        return landingDirectory ?? .workspace(defaultChatDirectory)
    }

    func directoryForChat(_ id: UUID?) -> URL? { chatDirectoryBinding(id)?.resolve() }

    func transcriptFolder(for entry: Entry) -> URL? {
        // Legacy entries never recorded a custom directory. Do not infer one
        // from whichever chat or turn happens to be visible now.
        if let origin = entry.workingDirectory { return origin.resolve() }
        return ChatDirectory.workspace(defaultChatDirectory).resolve()
    }

    func showDirectoryError() {
        let message = t("工作目录已移动、被替换或无法访问。请重新选择工作目录，草稿已保留。",
                        "Working folder unavailable or replaced. Choose it again. Your draft is preserved.")
        chatInput.error = message
        flash(message)
    }

    @discardableResult
    func selectChatDirectory(_ url: URL) -> Bool {
        guard let binding = ChatDirectory.local(url) else { showDirectoryError(); return false }
        return selectChatDirectory(binding)
    }

    @discardableResult
    func selectChatDirectory(_ binding: ChatDirectory) -> Bool {
        guard !currentChatBusy, !homeCollaborationBusy, chatInput.pendingTransfers == 0, attachmentReview == nil,
              !voice.active else {
            flash(t("请等待当前对话或附件处理结束后切换目录。", "Finish the turn or attachment check before switching folders."))
            return false
        }
        guard binding.resolve() != nil else { showDirectoryError(); return false }
        if let id = chatID {
            guard let index = desk.chats.firstIndex(where: { $0.id == id }) else { return false }
            let old = desk.chats[index].workingDirectory
            if old != binding {
                desk.chats[index].workingDirectory = binding
                if storageProblem {
                    desk.chats[index].workingDirectory = old
                    flash(t("工作目录未能保存，已保留之前的选择。", "Could not save the working folder. Previous selection kept."))
                    return false
                }
            }
        } else {
            landingDirectory = binding
        }
        chatInput.error = nil
        refreshChatDirectory(reselected: true)
        if let id = chatID, WorkTabs.shared.homeTeams[id]?.memoryApp === self {
            _ = collaborationEndpoint(id)
        }
        return true
    }

    func refreshChatDirectory(reselected: Bool = false) {
        let url = directoryForChat(chatID)
        if reselected || chatInput.folder != url {
            // Re-selecting the same path after replacement is a new identity.
            chatInput.installedSkills = []
            chatInput.providerCatalog = []
            chatInput.providerFolder = nil
            chatInput.folder = url
            chatInput.homeDirectoryRevision &+= 1
        }
    }

    /// Mobile requests must not inherit, consume or overwrite a parked composer.
    func withTemporaryChat(_ id: UUID?, _ body: () throws -> Void) rethrows {
        let original = (chatID, chatInput.address, landingDirectory, chatInput.composerChoice)
        defer {
            chatInput.address = original.1
            chatID = original.0
            landingDirectory = original.2
            chatInput.bindConfiguration(activeChat?.homeConfiguration, preserving: original.3)
            refreshChatDirectory()
        }
        landingDirectory = nil
        chatInput.address = id ?? UUID()
        chatID = id
        refreshChatDirectory()
        try body()
    }
}

extension OddotStore {
    // Memory chat has its own restricted workspace and never belongs to a Home project.
    var directoryForMemoryTranscript: URL? { ChatDirectory.workspace(defaultChatDirectory).resolve() }

    func restoreEntryDirectory(_ item: Entry) -> Bool {
        let original = item.workingDirectory ?? .workspace(defaultChatDirectory)
        if original.resolve() == nil { showDirectoryError(); return false }
        if original == chatDirectoryBinding(chatID) { return true }
        guard draft.isEmpty, chatInput.files.isEmpty, chosen.isEmpty else {
            flash(t("当前草稿属于其他目录，请先保存或发送草稿。", "Save or send your draft before editing a message from another folder."))
            return false
        }
        return selectChatDirectory(original)
    }
}
