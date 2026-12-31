import Foundation

/// Synthetic provider records only. The companion script isolates HOME and
/// routes the two native Codex protocol calls to the local fixture.
@MainActor enum DirectoryDesktopChecks {
    private enum Failure:Error { case check(String) }
    private static func check(_ ok:Bool,_ label:String) throws {
        if !ok {throw Failure.check(label)}
    }
    static func run(_ root:URL) async throws {
        let fm=FileManager.default
        let a=root.appendingPathComponent("A 项目/same",isDirectory:true)
        let b=root.appendingPathComponent("B 项目/same",isDirectory:true)
        for url in [a,b] {try fm.createDirectory(at:url,withIntermediateDirectories:true)}
        let builtin=ConnectorBridge.home.appendingPathComponent("Workspace",isDirectory:true)
        let alternate=WorkHost(id:"other",name:"Other")
        let tab=WorkDesktopSession()
        tab.folder=a
        tab.draft="codex A"
        tab.configure(.antigravity)
        try check(tab.draft.isEmpty && tab.workspacePath.path==builtin.path,"provider starts in Workspace")
        tab.folder=b
        tab.draft="agy B"
        tab.configure(.codex)
        try check(tab.draft=="codex A" && tab.workspacePath.path==a.path,"restore Codex draft and folder")
        tab.toggleWindow()
        try check(tab.draft.isEmpty && tab.workspaceName==nil,"client-managed window is isolated")
        tab.draft="window"
        tab.toggleWindow()
        try check(tab.draft=="codex A" && tab.workspacePath.path==a.path,"restore native mode")
        tab.configure(nil)
        tab.workspace=WorkOrcaTree(id:"shared-id",title:"Local")
        tab.orcaProvider = .antigravity
        tab.draft="local chat"
        tab.host=alternate
        try check(tab.workspace==nil && tab.draft.isEmpty && tab.orcaProvider == .codex,"new device")
        tab.workspace=WorkOrcaTree(id:"shared-id",title:"Remote")
        tab.draft="remote chat"
        tab.configure(.codex)
        try check(tab.workspacePath.path==builtin.path && tab.draft.isEmpty,"per-host draft")
        tab.folder=b
        tab.draft="codex B"
        tab.configure(nil)
        try check(tab.draft=="remote chat" && tab.workspaceName=="Remote","restore remote workspace")
        tab.host = .local
        try check(tab.draft=="local chat" && tab.workspaceName=="Local" && tab.orcaProvider == .antigravity,
                  "same worktree ID on different devices")
        tab.configure(.antigravity)
        try check(tab.draft=="agy B" && tab.workspacePath.path==b.path,"restore Antigravity draft and folder")
        tab.configure(.codex)
        try check(tab.draft=="codex A" && tab.workspacePath.path==a.path,"return from another device")

        let id=UUID().uuidString
        let record=DesktopRecord(provider:.codex,native:id,title:"Existing",folder:b,updated:Date())
        tab.targets=tab.listedChannels([record],agent:.codex)
        tab.select(record.managedID)
        tab.state = .choose
        tab.draft="existing B"
        tab.folder=a
        try check(tab.workspacePath.path==b.path && tab.canSend && !tab.composeBranch(),
                  "old conversation keeps its directory and cannot replace a pending new draft")
        tab.composeNew()
        try check(tab.draft=="codex A" && tab.workspacePath.path==a.path,"old chat did not retarget new draft")
        tab.discardDraft(tab.draftID)
        try check(tab.workspacePath.path==builtin.path && tab.draft.isEmpty,"discard releases directory")
        tab.select(record.managedID)
        try check(tab.draft=="existing B" && tab.composeBranch() && tab.workspacePath.path==b.path,
                  "explicit fork inherits the correct directory")
        await tab.create()
        try check(tab.target?.channel?.resolvedFolder?.path==b.path,"create native chat in branch directory")
        tab.composeNew()
        try check(tab.workspacePath.path==builtin.path,"next independent chat starts in Workspace")
        tab.select(record.managedID)
        guard let original=tab.target,let channel=original.channel else {throw Failure.check("missing channel")}
        let mark=DesktopBookmark(owner:UUID(),route:original.id,stable:record.managedID,
                                 orcaHost:nil,windowMode:false,directory:channel.directory)
        let restored=try JSONDecoder().decode(DesktopBookmark.self,from:JSONEncoder().encode(mark))
        try check(restored.matches(original),"directory survives bookmark serialization")
        var legacy=mark
        legacy.directory=nil
        let old=try JSONDecoder().decode(DesktopBookmark.self,from:JSONEncoder().encode(legacy))
        try check(old.matches(original),"pre-directory bookmark still matches provider ID")
        var moved=record
        moved.folder=a
        tab.targets=tab.listedChannels([moved],agent:.codex)
        try check(tab.folderUnavailable && !tab.canSend && tab.draft=="existing B" && !restored.matches(original),
                  "catalog change cannot retarget a draft")
        let other=DesktopChannel(.codex,folder:a,record:moved)
        try check(!restored.matches(other.entry),"same native ID in a different folder after restart")
        let reopened=WorkDesktopSession()
        let unrelated=DesktopRecord(provider:.codex,native:UUID().uuidString,title:record.title,folder:a,updated:Date())
        reopened.targets=reopened.listedChannels([moved,unrelated],agent:.codex,restoring:[restored])
        reopened.select(record.managedID)
        try check(reopened.folderUnavailable && reopened.workspacePath.path==b.path,
                  "direct native list must honor persisted directory identity")
        reopened.select(unrelated.managedID)
        try check(!reopened.folderUnavailable && reopened.workspacePath.path==a.path,
                  "unrelated conversation with identical title remains independent")
        let oldList=WorkDesktopSession().listedChannels([moved],agent:.codex,restoring:[old])
        try check(oldList.first?.channel?.resolvedFolder?.path==a.path,"legacy bookmark relies on provider cwd")
        tab.targets=tab.listedChannels([record],agent:.codex)
        try check(tab.canSend && tab.workspacePath.path==b.path,"original catalog restored")
        try check(DesktopCatalog.workingFolder("")==nil && DesktopCatalog.workingFolder("relative")==nil &&
                  DesktopCatalog.workingFolder("/bad\0suffix")==nil,"missing or malformed cwd never falls back home")

        if !OddotEdition.isDeepSeek {
            let native=WorkDesktopSession()
            native.folder=a
            await native.create()
            guard let target=native.target?.channel else {throw Failure.check("new native channel")}
            for token in ["DIR_DESKTOP_NEW","DIR_DESKTOP_RESUME"] {
                let result=try await target.send(token,observer:nil,progress:nil,allowed:{true})
                let marker=token+".marker"
                let cwd=try String(contentsOf:a.appendingPathComponent(marker),encoding:.utf8)
                let actual=URL(fileURLWithPath:cwd).resolvingSymlinksInPath()
                try check(actual.path==a.resolvingSymlinksInPath().path && result==token &&
                          !fm.fileExists(atPath:b.appendingPathComponent(marker).path),
                          "native child and protocol cwd: "+token)
                native.composeNew()
                native.folder=b
            }
        }

        let pending=WorkDesktopSession()
        pending.folder=b
        pending.draft="keep me"
        let backup=root.appendingPathComponent("original",isDirectory:true)
        try fm.moveItem(at:b,to:backup)
        try fm.createSymbolicLink(at:b,withDestinationURL:a)
        try check(pending.folderUnavailable && !pending.canSend && !tab.canSend && !channel.available,
                  "directory replaced by symlink")
        await pending.create()
        try check(pending.target==nil && pending.draft=="keep me","failed creation preserves draft")
        do {
            _=try await channel.send("must never launch",observer:nil,progress:nil,allowed:{true})
            throw Failure.check("invalid native channel dispatched")
        } catch WorkIssue.authorization {}
        try fm.removeItem(at:b)
        try fm.createDirectory(at:b,withIntermediateDirectories:false)
        let replacement=WorkDesktopSession().listedChannels([record],agent:.codex,restoring:[restored])
        try check(replacement.first?.channel?.available==false,"same-path replacement blocked after restart")
        try check(!pending.canSend && !channel.available && !restored.matches(original),
                  "same path with new directory identity")
        pending.folder=b
        try check(pending.canSend && !channel.available && pending.draft=="keep me",
                  "explicit re-selection repairs only that draft")
        print("PASS Desktop directories, provider and host isolation, branches, bookmarks and invalidation")
    }
}
