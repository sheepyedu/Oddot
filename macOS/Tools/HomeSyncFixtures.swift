import CryptoKit
import Foundation
import SQLite3

/// Test-only caches. Supply a disposable non-default root and place the output
/// of package_wechat.py --fixture next to the test binary. No reader is run.
@MainActor enum HomeSyncFixtures {
    private static let table = "Msg_" + DreamInputs.hex(Insecure.MD5.hash(data: Data("peer".utf8)))
    private static let messages = "wechat/snapshot/message/message_0.db"

    private static func requireFixture(_ root: URL) throws {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let path = root.resolvingSymlinksInPath().path
        guard env["CFFIXED_USER_HOME"] == env["HOME"], env["HOME"] != nil,
              path.hasPrefix(home.path + "/"), path != ConnectorBridge.home.resolvingSymlinksInPath().path
        else { throw CocoaError(.fileWriteNoPermission) }
    }

    static func session(_ root:URL) throws {
        try requireFixture(root)
        let profile = root.deletingLastPathComponent()
        let id = UUID().uuidString
        let path = ".codex/sessions/rollout-sample-" + id + ".jsonl"
        try write("""
            {"type":"response_item","payload":{"type":"message","role":"user","content":"test question"}}
            {"type":"response_item","payload":{"type":"message","role":"assistant","content":"test answer"}}
            """, to:path,root:profile)
        try sql(root, "codex/refs.sqlite3", """
            CREATE TABLE runs(host,at);
            INSERT INTO runs VALUES ('local','2026-12-31T09:00:00Z');
            CREATE TABLE threads(id,cwd,updated,history,rollout,host,subagent);
            INSERT INTO threads VALUES ('\(id)','/Project',1,NULL,'\(profile.appendingPathComponent(path).path)','local',0);
            """)
    }

    static func seed(root: URL, defaults: UserDefaults) throws {
        try requireFixture(root)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: root.appendingPathComponent("feishu").path),
              !fm.fileExists(atPath: root.appendingPathComponent("wechat").path)
        else { throw CocoaError(.fileWriteNoPermission) }
        let archive = WeChatPackage.path(root)
        if !fm.fileExists(atPath: archive.path) {
            let fixture = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
                .appendingPathComponent("Oddot-WeChat.zip")
            try WeChatPackage(fixture).install(root: root)
        }
        let digest = try WeChatPackage(archive).digest
        try write(String(repeating: "a", count: 32), to: "connectors/connections/feishu:default.ref", root: root)
        try write("", to: "feishu/use-token", root: root)
        try write(#"{"ids":["demo"],"uid":"me"}"#, to: "feishu/settings.json", root: root)
        try sql(root, "feishu/messages.sqlite3", """
            CREATE TABLE messages(id PRIMARY KEY,ts,mine,chat,sender,kind,deleted,text);
            CREATE TABLE chats(id,name,active,error,mode,synced);
            CREATE TABLE account(uid);
            INSERT INTO account VALUES('me');
            INSERT INTO chats VALUES('demo','Fixture',1,NULL,'p2p',1);
            """)
        try sql(root, "wechat/snapshot/contact/contact.db", """
            CREATE TABLE contact(username,remark,nick_name,delete_flag,verify_flag);
            INSERT INTO contact VALUES('peer','Fixture','',0,0);
            """)
        try sql(root, messages, """
            CREATE TABLE Name2Id(user_name,is_session);
            INSERT INTO Name2Id VALUES('peer',1);
            CREATE TABLE \(table)(local_id INTEGER PRIMARY KEY,server_id,create_time,real_sender_id,message_content,local_type);
            """)
        try WeChatSnapshot.configure(root, enabled: true)
        defaults.set(digest, forKey: "oddot.connector.wechat.package.v1")
        for id in ["wechat", "feishu"] { try insert(id, root: root, fresh: false) }
    }

    static func publish(_ id: String, root: URL) throws {
        try requireFixture(root)
        try insert(id, root: root, fresh: true)
    }

    private static func insert(_ id: String, root: URL, fresh: Bool) throws {
        let timestamp = Int(Date().timeIntervalSince1970) - (fresh ? 0 : 7200)
        let text = fresh ? "oddot_fresh_7391" : "oddot_old_7391"
        let n = fresh ? 2 : 1
        switch id {
        case "feishu":
            try sql(root, "feishu/messages.sqlite3", """
                INSERT OR REPLACE INTO messages VALUES('m\(n)',\(timestamp * 1000),0,'demo','peer','text',0,'\(text)');
                """)
            try write(#"{"ok":true,"time":\#(timestamp)}"#, to: "feishu/status.json", root: root)
        case "wechat":
            try sql(root, messages, "INSERT OR REPLACE INTO \(table) VALUES(\(n),\(100+n),\(timestamp),1,'\(text)',1);")
            try write(#"{"last_ok":\#(timestamp),"sessions":1,"messages":\#(n)}"#, to: "wechat/status.json", root: root)
        default: throw CocoaError(.fileWriteInvalidFileName)
        }
    }

    private static func write(_ text: String, to path: String, root: URL) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: .atomic)
    }

    private static func sql(_ root: URL, _ path: String, _ statement: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(file.path, &db) == SQLITE_OK, sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK
        else { throw CocoaError(.fileWriteUnknown) }
    }
}
