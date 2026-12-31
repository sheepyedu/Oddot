import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The only durable association is (chat UUID, message UUID, ordinal). Neither the
/// bookmark nor a cached image is part of Entry, its exports, or model history.
struct ChatAttachmentStore: Sendable {
    let home: URL
    let chat: UUID
    private func location(_ id: UUID) -> URL {
        root.appendingPathComponent(chat.uuidString + "-" + id.uuidString, isDirectory: true)
    }

    struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds, nanos: Int
        init(_ url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }
    private var root: URL { home.appendingPathComponent("chat-attachments-v1", isDirectory: true) }
    private var manager: FileManager { .default }
    private func folder(_ id: UUID, create: Bool = false) throws -> URL {
        if create { try manager.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        let directory = location(id)
        for url in [root, directory] {
            if create && !manager.fileExists(atPath: url.path) {
                try manager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            }
            let attrs = try manager.attributesOfItem(atPath: url.path)
            guard attrs[.type] as? FileAttributeType == .typeDirectory,
                  attrs[.ownerAccountID] as? UInt32 == getuid(),
                  let mode = attrs[.posixPermissions] as? Int, mode & 0o077 == 0 else {
                throw CocoaError(.fileReadNoPermission)
            }
        }
        return directory
    }

    private struct Reference: Codable {
        let label: String
        let bookmark: Data?
        let inode: UInt64
        let volume: String?

        init(_ url: URL, label: String, cached: Bool) throws {
            self.label = label
            let info = try url.resourceValues(forKeys: [.volumeUUIDStringKey])
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let inode = attrs[.systemFileNumber] as? UInt64 else { throw CocoaError(.fileReadUnknown) }
            self.inode = inode
            volume = info.volumeUUIDString
            bookmark = cached ? nil : try url.bookmarkData(options: [.withoutImplicitSecurityScope])
        }
    }
    private func image(_ dir: URL, _ index: Int) -> URL {
        dir.appendingPathComponent("Pasted-\(index + 1).png")
    }
    private func write(_ bytes: Data, to file: URL) throws {
        // Give the new file private permissions before it becomes visible.
        let dir = file.deletingLastPathComponent()
        let staging = dir.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: staging) }
        guard manager.createFile(atPath: staging.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(staging.path, file.path) == 0 else { throw CocoaError(.fileWriteNoPermission) }
    }
    func save(_ batch: HomeAttachmentBatch, for id: UUID) throws {
        guard !batch.accepted.isEmpty else { return }
        guard batch.issues.isEmpty, !manager.fileExists(atPath: location(id).path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let dir = try folder(id, create: true)
        do {
            for (index, item) in batch.accepted.enumerated() {
                var url = try Self.readable(item.source)
                if let data = item.pasted {
                    url = image(dir, index)
                    try write(data, to: url)
                }
                let ref = try Reference(url, label: item.label, cached: item.pasted != nil)
                if item.pasted == nil, try Identity(url) != item.identity { throw CocoaError(.fileReadUnknown) }
                try write(try PropertyListEncoder().encode(ref), to: dir.appendingPathComponent("\(index).plist"))
            }
        } catch {
            try? manager.removeItem(at: dir)
            throw error
        }
    }
    /// Only a user-selected URL can repair an old or missing association.
    /// Do not use a filename, current project, recent files or Spotlight as a fallback.
    func relink(_ url: URL, id: UUID, index: Int, label: String) throws {
        let source = try Self.readable(url)
        let dir = try folder(id, create: true)
        let ref = try Reference(source, label: label, cached: false)
        try write(try PropertyListEncoder().encode(ref), to: dir.appendingPathComponent("\(index).plist"))
        let old = image(dir, index)
        if source != old && (try? manager.attributesOfItem(atPath: old.path)[.type] as? FileAttributeType) == .typeRegular {
            try? manager.removeItem(at: old)
        }
    }
    func resolve(_ id: UUID, index: Int, label: String) throws -> URL {
        let dir = try folder(id)
        let file = dir.appendingPathComponent("\(index).plist")
        let attrs = try manager.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? Int, size <= 1_048_576 else { throw CocoaError(.fileReadCorruptFile) }
        let ref = try PropertyListDecoder().decode(Reference.self, from: Data(contentsOf: file))
        guard ref.label == label else { throw CocoaError(.fileReadUnknown) }
        var stale = false
        let source: URL
        if let bookmark = ref.bookmark {
            source = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        } else { source = image(dir, index) }
        guard (try manager.attributesOfItem(atPath: source.path)[.systemFileNumber] as? UInt64) == ref.inode,
              try source.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString == ref.volume,
              !source.pathComponents.contains(".Trash"), !source.pathComponents.contains(".Trashes") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let url = try Self.readable(source)
        if stale, let fresh = try? Reference(url, label: label, cached: false),
           let data = try? PropertyListEncoder().encode(fresh) {
            try? write(data, to: file)
        }
        return url
    }
    func discard(_ id: UUID) {
        if let dir = try? folder(id) { try? manager.removeItem(at: dir) }
    }
    func fork(_ id: UUID, to destination: UUID, chat: UUID, labels: [String]) {
        let target = ChatAttachmentStore(home: home, chat: chat)
        guard let original = try? folder(id), let dir = try? target.folder(destination, create: true) else { return }
        for (index, label) in labels.enumerated() {
            guard let url = try? resolve(id, index: index, label: label) else { continue }
            do {
                let cached = url == image(original, index).resolvingSymlinksInPath()
                let source = cached ? image(dir, index) : url
                if cached { try manager.copyItem(at: url, to: source) }
                let ref = try Reference(source, label: label, cached: cached)
                try write(try PropertyListEncoder().encode(ref), to: dir.appendingPathComponent("\(index).plist"))
            } catch { continue }
        }
    }
    static func readable(_ file: URL) throws -> URL {
        guard file.isFileURL, file.host?.isEmpty != false else { throw CocoaError(.fileReadUnsupportedScheme) }
        let source = file.resolvingSymlinksInPath().standardizedFileURL
        let attrs = try FileManager.default.attributesOfItem(atPath: source.path)
        guard let kind = attrs[.type] as? FileAttributeType, kind == .typeRegular || kind == .typeDirectory,
              FileManager.default.isReadableFile(atPath: source.path) else { throw CocoaError(.fileReadNoPermission) }
        return source
    }
}

/// Inspect each candidate independently. A failed candidate consumes neither
/// another file's byte budget nor one of its 32 slots.
struct HomeAttachmentBatch: Sendable {
    struct Accepted {
        let source: URL
        let label: String
        let pasted: Data?
        let cost: Int
        let identity: ChatAttachmentStore.Identity
    }
    struct Issue: Equatable {
        let index: Int?
        let label: String
        let reason: String
    }
    private enum Problem: Error {
        case blank, malformed, tooLarge, total, image, duplicate, count, unsupported
        func message(_ en: Bool) -> String {
            switch self {
            case .blank: return en ? "Empty or whitespace only" : "文件为空或只有空白"
            case .malformed: return en ? "Invalid UTF-8 or embedded NUL" : "不是有效的 UTF-8 文本或包含 NUL"
            case .tooLarge: return en ? "Exceeds the per-file limit" : "超过单个文件大小上限"
            case .total: return en ? "Exceeds this message’s size limit" : "超过本条消息的总大小上限"
            case .image: return en ? "Damaged or invalid image" : "图片损坏或格式不符"
            case .duplicate: return en ? "Already attached" : "重复选择了同一个文件"
            case .count: return en ? "Maximum of 32 attachments" : "每条消息最多 32 个附件"
            case .unsupported: return en ? "This model does not accept images" : "当前模型不支持图片"
            }
        }
    }
    private(set) var accepted = [Accepted]()
    private(set) var issues = [Issue]()
    private(set) var suffix = ""
    private(set) var images = [URL]()
    var urls: [URL] { accepted.map(\.source) }

    // The complete prompt is assembled on the main actor after the file reads.
    // Recheck its actual budget before accepting a single item from the batch.
    func fitting(promptBytes: Int, english: Bool) -> Self {
        guard issues.isEmpty, promptBytes + suffix.utf8.count > 512_000 else { return self }
        var result = self
        result.accepted = []
        var remaining = 512_000 - promptBytes
        for (index, item) in accepted.enumerated() {
            if item.cost > remaining {
                result.issues.append(Issue(index: index, label: item.label, reason: Problem.total.message(english)))
            } else {
                remaining -= item.cost
                result.accepted.append(item)
            }
        }
        return result
    }

    init(files: [URL], temporary: Set<URL>, agent: WorkAgent, fullAccess: Bool, english: Bool,
         promptBytes: Int, imageUnsupported: Bool = false, rejected: [Issue] = []) {
        var seen = Set<URL>()
        var imageBytes = 0, fragments = ""
        var references = [URL]()
        for (index, file) in files.enumerated() {
            let pasted = temporary.contains(file)
            let label = pasted ? (english ? "Pasted image" : "粘贴图片") : file.lastPathComponent
            do {
                guard accepted.count < 32 else { throw Problem.count }
                let url = try ChatAttachmentStore.readable(file)
                guard seen.insert(url).inserted else { throw Problem.duplicate }
                let identity = try ChatAttachmentStore.Identity(url)
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                let prior = suffix.utf8.count
                var fragment = ""
                var sendReference = true
                var content: Data?
                if info.isRegularFile == true {
                    guard let size = info.fileSize, size > 0 else { throw Problem.blank }
                    let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
                    guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
                    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                    defer { try? handle.close() }
                    var opened = stat()
                    guard fstat(fd, &opened) == 0, opened.st_dev == identity.device, opened.st_ino == identity.inode,
                          opened.st_mode & S_IFMT == S_IFREG, opened.st_size == size else { throw CocoaError(.fileReadUnknown) }
                    if WorkFiles.inlineImage(file) {
                        guard !imageUnsupported else { throw Problem.unsupported }
                        guard size <= (agent == .claude ? 5_000_000 : 20_000_000) else { throw Problem.tooLarge }
                        guard size + imageBytes <= (agent == .codex ? 64_000_000 : 20_000_000) else { throw Problem.total }
                        guard let data = try handle.read(upToCount: size + 1), data.count == size,
                              let source = CGImageSourceCreateWithData(data as CFData, nil),
                              CGImageSourceGetStatus(source) == .statusComplete,
                              let type = CGImageSourceGetType(source) as String?,
                              type == UTType(filenameExtension: file.pathExtension)?.identifier,
                              CGImageSourceCreateThumbnailAtIndex(source, 0, [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: 32
                              ] as CFDictionary) != nil else { throw Problem.image }
                        sendReference = false
                        imageBytes += size
                        images.append(file)
                        if pasted { content = data }
                    } else if WorkFiles.textFile(file), size <= WorkFiles.textLimit {
                        guard let data = try handle.read(upToCount: size + 1), data.count == size,
                              !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw Problem.malformed }
                        guard text.unicodeScalars.contains(where: { !$0.properties.isWhitespace && $0.value != 0xfeff }) else {
                            throw Problem.blank
                        }
                        fragment = try WorkFiles.textFragment(name: label, text: text)
                        guard promptBytes + suffix.utf8.count + fragment.utf8.count <= 512_000 else { throw Problem.total }
                        sendReference = fullAccess
                    } else if WorkFiles.textFile(file) && !fullAccess {
                        throw Problem.tooLarge
                    }
                }
                if sendReference {
                    // Preserve the existing explicit file/folder reference transport.
                    // No saved bookmark, cached copy or historical URL is used here.
                    let paths = try WorkFiles(references + [file], agent).prompt("")
                    guard promptBytes + paths.utf8.count + fragments.utf8.count + fragment.utf8.count <= 512_000 else { throw Problem.total }
                    references.append(file)
                    suffix = paths + fragments
                }
                fragments += fragment
                suffix += fragment
                accepted.append(Accepted(source: file, label: label, pasted: content, cost: suffix.utf8.count - prior, identity: identity))
            } catch {
                let reason = (error as? Problem)?.message(english)
                    ?? (english ? "Unavailable or no read permission" : "文件不可用或无读取权限")
                issues.append(Issue(index: index, label: label, reason: reason))
            }
        }
        issues += rejected
    }
}

/// Desktop submission and queue draining do file I/O, image decoding and
/// bookmark creation outside the main actor, before any provider is started.
struct PreparedChatAttachments: Sendable {
    let id = UUID()
    let batch: HomeAttachmentBatch
    let files: WorkFiles?
    let staged: Bool

    init(batch: HomeAttachmentBatch, agent: WorkAgent, store: ChatAttachmentStore?) throws {
        self.batch = batch
        staged = store != nil && batch.issues.isEmpty && !batch.accepted.isEmpty
        if batch.issues.isEmpty {
            var checked = try WorkFiles(batch.images, agent)
            if agent == .claude { try checked.prepareClaudeImages() }
            files = checked
        } else { files = nil }
        if staged { try store?.save(batch, for: id) }
    }
}
