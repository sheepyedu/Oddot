import AppKit
import Darwin
import Foundation

/// The only authority for the source is the running bundle. Never accept a path
/// from the feed, an IPC client, command line, cached journal, or preferences.
enum UpdateLocation {
    enum Issue: UInt8, Error {
        case translocated = 10, readOnly, permissions, unsafe, unsupportedDisk, space, changed, alreadyInstalled
        case occupied, package, identity, installer, incomplete

        var canInstallInHome: Bool {
            switch self {
            case .translocated, .readOnly, .permissions: return true
            default: return false
            }
        }

        func message(english: Bool) -> String {
            func t(_ zh: String, _ en: String) -> String { english ? en : zh }
            switch self {
            case .translocated: return t("macOS 正在临时隔离位置运行此应用，无法原地更新。", "macOS is running this copy from a temporary, isolated location.")
            case .readOnly: return t("应用位于只读磁盘映像或只读目录，无法原地更新。", "This copy is on a read-only volume or disk image.")
            case .permissions: return t("无法写入应用所在文件夹。请检查文件夹权限，或安装到个人应用程序目录。", "Cannot write to the app folder. Check its permissions or install in your Applications folder.")
            case .unsafe: return t("当前位置包含链接、临时目录或不安全的共享目录，无法安全替换应用。", "A link, temporary location or shared directory prevents a safe update.")
            case .unsupportedDisk: return t("仅支持在本机内置磁盘上安全替换应用。请先将应用移至本机。", "Move this app to a local internal volume that supports safe replacement.")
            case .space: return t("本机可用空间不足。请释放磁盘空间后重试。", "There is not enough space to stage this update. Free some disk space and retry.")
            case .changed: return t("应用或所在目录在更新期间已改变。请从原位置重新打开应用后检查更新。", "The app or its folder changed during the update. Reopen the app and check again.")
            case .alreadyInstalled: return t("目标位置已有应用，未覆盖。请在 Finder 中确认并打开已安装的版本。", "An app already exists at the destination. Open the installed copy in Finder.")
            case .occupied: return t("同一份应用仍有其他实例运行。请先关闭其他实例。", "Another instance is using this copy. Close the other instance first.")
            case .package: return t("安装包未通过完整性检查。已保留当前版本，请重新检查更新。", "Package verification failed. Your current version was kept. Check again.")
            case .identity: return t("应用身份、签名或更新密钥不匹配，已停止安装。", "The app identity, signature or update key does not match. Installation stopped.")
            case .installer: return t("安装程序未就绪。已保留当前版本，请重试。", "The installer did not become ready. Your current version was kept. Try again.")
            case .incomplete: return t("上次安装尚未确认，已保留恢复副本。请检查应用位置和可用空间。", "The previous installation is unconfirmed. Its recovery copy is preserved. Check the location and disk space.")
            }
        }
    }

    struct Identity: Equatable, Codable {
        let device: dev_t
        let inode: ino_t

        init(_ url: URL, owner: Bool = true, privateOnly: Bool = false) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw Issue.permissions }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw Issue.unsafe }
            guard !owner || info.st_uid == getuid() else { throw Issue.permissions }
            guard !privateOnly || info.st_mode & 0o077 == 0 else { throw Issue.unsafe }
            device = info.st_dev
            inode = info.st_ino
        }

        func openDirectory(_ url: URL) throws -> Int32 {
            let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw Issue.permissions }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_dev == device, info.st_ino == inode else {
                close(fd)
                throw Issue.changed
            }
            return fd
        }

        func matches(at fd: Int32, name: String) -> Bool {
            var info = stat()
            return fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 &&
                info.st_mode & S_IFMT == S_IFDIR && info.st_dev == device && info.st_ino == inode
        }
    }

    static var running: URL { Bundle.main.bundleURL.standardizedFileURL }
    static var personal: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications") }
    static var personalName: String { OddotEdition.isDeepSeek ? "Oddot DeepSeek.app" : "Oddot.app" }

    static func checkParent(_ parent: URL) throws {
        guard parent.isFileURL, parent.path == parent.standardizedFileURL.path,
              parent.resolvingSymlinksInPath().path == parent.path,
              !parent.pathComponents.contains(where: {
                  $0 == "AppTranslocation" || $0 == ".Trash" || $0.hasPrefix(".oddot-update-") || $0.lowercased().hasSuffix(".app")
              })
        else { throw Issue.unsafe }
        // Directly installed system apps may be in an admin-owned directory.
        // Never trust a path writable by another unprivileged account.
        var cursor = parent
        while cursor.path != "/" {
            var s = stat()
            guard lstat(cursor.path, &s) == 0 else { throw Issue.permissions }
            let admin = s.st_uid == 0 && s.st_gid == 80
            guard s.st_mode & S_IFMT == S_IFDIR, s.st_uid == 0 || s.st_uid == getuid(),
                  s.st_mode & 0o002 == 0, s.st_mode & 0o020 == 0 || admin else { throw Issue.unsafe }
            cursor.deleteLastPathComponent()
        }
        guard let volume = try? parent.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeIsInternalKey,
            .volumeIsLocalKey, .volumeSupportsSwapRenamingKey]) else { throw Issue.permissions }
        if volume.volumeIsReadOnly == true { throw Issue.readOnly }
        guard volume.volumeIsLocal == true, volume.volumeIsInternal == true,
              volume.volumeSupportsSwapRenaming == true,
              try Identity(parent, owner: false).device == Identity(FileManager.default.homeDirectoryForCurrentUser, owner: false).device
        else { throw Issue.unsupportedDisk }
        guard access(parent.path, R_OK | W_OK | X_OK) == 0 else { throw Issue.permissions }
    }

    static func check(_ app: URL, requiredBytes: Int64 = 0) throws {
        if app.pathComponents.contains("AppTranslocation") { throw Issue.translocated }
        guard app.isFileURL, app.pathExtension.lowercased() == "app",
              app.lastPathComponent != ".app", app.standardizedFileURL.path == app.path,
              app.resolvingSymlinksInPath().path == app.path else { throw Issue.unsafe }
        if (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true { throw Issue.readOnly }
        let parent = app.deletingLastPathComponent()
        try checkParent(parent)
        let current = try Identity(app)
        guard try Identity(parent, owner: false).device == current.device else { throw Issue.unsupportedDisk }
        var s = stat()
        guard lstat(app.path, &s) == 0, s.st_mode & 0o022 == 0, s.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) == 0,
              access(app.path, R_OK | X_OK) == 0 else { throw Issue.permissions }
        try checkSpace(parent, requiredBytes)
    }

    static func checkSpace(_ directory: URL, _ requiredBytes: Int64) throws {
        guard requiredBytes > 0 else { return }
        if let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           Int64(free) < requiredBytes { throw Issue.space }
    }

    static func destination(in folder: URL, create: Bool) throws -> URL {
        var st = stat()
        if create, lstat(folder.path, &st) != 0 && errno == ENOENT {
            try checkParent(folder.deletingLastPathComponent())
            guard mkdir(folder.path, 0o700) == 0 || errno == EEXIST else { throw Issue.permissions }
        }
        try checkParent(folder)
        _ = try Identity(folder)
        let target = folder.appendingPathComponent(personalName)
        guard lstat(target.path, &st) != 0, errno == ENOENT else { throw Issue.alreadyInstalled }
        return target
    }

    static func occupied(_ url: URL, excluding: Set<pid_t>) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let identity = try? Identity(url, owner: false)
        return NSRunningApplication.runningApplications(withBundleIdentifier: ReleaseFeed.bundleID).contains { instance in
            guard !excluding.contains(instance.processIdentifier), !instance.isTerminated,
                  let other = instance.bundleURL else { return false }
            if other.resolvingSymlinksInPath().path == path { return true }
            guard let identity else { return false }
            return (try? Identity(other, owner: false)) == identity
        }
    }
}
