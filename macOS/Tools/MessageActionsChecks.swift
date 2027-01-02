import SwiftUI

@main @MainActor enum MessageActionsChecks {
    static func main() async throws {
        let draft = "  已写好的草稿 @文档\n保留换行\n"
        let quoted = TranscriptQuote.draft(draft,replyingTo:"/plan\r\n\r\n下一步",by:"小组 A\nCodex",english:false)
        let parts = TranscriptQuote.split(quoted)
        precondition(parts?.header == "回复 小组 A Codex：" && parts?.rest == draft)
        precondition(parts?.excerpt == "/plan\n\n下一步")
        precondition(quoted.hasPrefix("> 回复 ") && quoted.contains("\n> /plan\n>\n> 下一步\n\n"))
        let second = TranscriptQuote.draft("",replyingTo:quoted,by:"You",english:true)
        precondition(TranscriptQuote.split(second)?.excerpt == draft.trimmingCharacters(in:.whitespacesAndNewlines))
        precondition(TranscriptQuote.split(second)?.rest == "")
        let huge = String(repeating:"👩‍🔬",count:550)
        let clip = TranscriptQuote.draft("",replyingTo:huge,by:"Claude Code",english:true)
        precondition(TranscriptQuote.split(clip)?.excerpt == String(huge.prefix(499)) + "…")
        precondition(TranscriptQuote.split("> Replying to You:\nhello") == nil)
        precondition(TranscriptQuote.draft(draft,replyingTo:"  ",by:"You",english:true) == draft)
        print("PASS quote, nesting, line endings, Unicode limit, command as quoted text, draft preserved")

        let plain = "页面 https://example.org/page 和 \u{60}https://example.org/script\u{60} [拒绝](file:///tmp/test) https://user:password@example.org"
        guard case .prose(let body,_) = WorkMarkdown(plain).blocks.first?.content else { preconditionFailure() }
        precondition(body.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.org/page"])
        print("PASS explicit web address detection, inline code, credentials and file scheme guarded")
        // The same paragraph previously dropped KaTeX as soon as a local file was present.
        let mixed = "圆 $x^2+y^2=25$ [预览](audit.pdf) 与 [图纸](图纸.pdf) [网站](https://example.org)"
        guard case .prose(let paragraph,_) = WorkMarkdown(mixed).blocks.first?.content else { preconditionFailure() }
        let (linked, files) = ChatRichParagraph.linkedText(paragraph)
        precondition(files.count == 2 && files[0].path == "audit.pdf" && InlineMath.contains(linked))
        let rendered = await MathTypesetter.shared.html(InlineMath.parts(linked, inlineFiles:files.count))
        guard let rendered else { preconditionFailure("Missing bundled KaTeX") }
        precondition(rendered.contains("<math") && rendered.contains("oddot-file://inline/0")
                     && rendered.contains("oddot-file://inline/1") && rendered.contains("https://example.org"))
        precondition(!rendered.contains("audit.pdf") && !rendered.contains("$x^2"))
        for uri in ["oddot-file://inline/2","oddot-file://other/0","oddot-file://inline/00",
                    "oddot-file://inline/-1","oddot-file://inline/0?a","oddot-file://inline/0#b",
                    "file:///0","javascript:alert(1)"] {
            precondition(InlineMath.fileIndex(URL(string:uri)!,count:files.count) == nil)
        }
        var forged = AttributedString("<img src=x>")
        forged.link = URL(string:"oddot-file://inline/0")
        precondition(InlineMath.parts(forged,inlineFiles:1).first?.text == "&lt;img src=x&gt;")
        precondition(!InlineMath.parts(linked).contains { $0.text.contains("oddot-file:") })
        print("PASS mixed inline formula, local/remote links, forged links, no paths in markup")

        let goal = ChatActivity.Step(id:"g",kind:.update,text:"OK 🧪",state:.done)
        var turn = ChatActivity(steps:[goal])
        precondition(ChatActivityView.displayed(turn,reply:goal.text).count == 1)
        turn.finish(.done)
        precondition(ChatActivityView.displayed(turn,reply:goal.text + "\n").isEmpty)
        precondition(turn.steps == [goal] && ChatActivityView.displayed(turn,reply:"OK").count == 1)
        let tool = ChatActivity.Step(id:"t",kind:.tool,text:"OK 🧪",state:.done)
        turn.steps = [goal,tool,goal]
        precondition(ChatActivityView.displayed(turn,reply:goal.text) == [goal,tool])
        turn.steps = [goal,tool]
        precondition(ChatActivityView.displayed(turn,reply:goal.text) == turn.steps)
        turn.steps = [.init(id:"image:1",kind:.update,text:goal.text,state:.done)]
        precondition(ChatActivityView.displayed(turn,reply:goal.text) == turn.steps)
        turn.steps = [goal]; turn.phase = .failed
        precondition(ChatActivityView.displayed(turn,reply:goal.text) == turn.steps)
        print("PASS completed text dedup only, no history mutation, tools, images and errors preserved")
        let fs = FileManager.default
        let fixture = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let base = fixture.appendingPathComponent("scope",isDirectory:true)
        let neighbor = fixture.appendingPathComponent("scope-other",isDirectory:true)
        try fs.createDirectory(at:base,withIntermediateDirectories:true)
        defer { try? fs.removeItem(at:fixture) }
        try fs.createDirectory(at:neighbor,withIntermediateDirectories:true)
        let reminder = ExtraSource.info("apple-reminders")!
        let marker = reminder.file(fixture,"failure")
        try fs.createDirectory(at:reminder.location(fixture),withIntermediateDirectories:true)
        for invalid in ["", "bad message", String(repeating:"x",count:129)] {
            try Data(invalid.utf8).write(to:marker)
            precondition(reminder.failureCode(fixture) == nil)
        }
        try Data("permission\n".utf8).write(to:marker)
        let problem = reminder.failureCode(fixture)
        precondition(problem == "permission")
        precondition(ExtraSourcePanel.message(problem,source:reminder.id,english:false).contains("隐私与安全性 → 提醒事项"))
        precondition(ExtraSourcePanel.message(problem,source:reminder.id,english:true).contains("Privacy & Security → Reminders"))
        precondition(!ExtraSourcePanel.message("reminders_read",source:reminder.id,english:true).contains("Privacy"))
        try fs.removeItem(at:marker)
        precondition(reminder.failureCode(fixture) == nil)
        print("PASS persisted permission, bounded failure marker, read failure and recovery")
        let sample = base.appendingPathComponent("示例 文档.swift")
        let other = neighbor.appendingPathComponent("test.swift")
        try Data().write(to:sample)
        try Data().write(to:other)
        try fs.createSymbolicLink(at:base.appendingPathComponent("link.swift"),withDestinationURL:other)
        try fs.createSymbolicLink(at:base.appendingPathComponent("dir"),withDestinationURL:neighbor)
        let md = "[文件](示例%20文档.swift#L7) \u{60}示例 文档.swift:42:5\u{60} [位置](<示例 文档.swift>) [重复](示例%20文档.swift#L7)"
        let paths = TranscriptFile.candidates(in:md)
        precondition(TranscriptFile.candidates(in:"文件 ./src/module.swift:18:2。").first?.path == "src/module.swift")
        precondition(TranscriptFile.candidates(in:"https://example.org/File.swift").isEmpty)
        let rootAlias = fixture.appendingPathComponent("alias")
        try fs.createSymbolicLink(at:rootAlias,withDestinationURL:base)
        precondition(paths.allSatisfy { $0.resolve(in:rootAlias) == nil })
        precondition(paths.count == 3 && paths.map(\.location) == ["#L7",":42:5",""])
        precondition(paths.allSatisfy { $0.resolve(in:base)?.path == sample.resolvingSymlinksInPath().path })
        precondition(TranscriptFile.parse(sample.absoluteString)?.resolve(in:base) != nil)
        precondition(TranscriptFile.parse(sample.path)?.resolve(in:base) != nil)
        for forbidden in ["/etc/passwd",other.path,"../scope-other/test.swift","./../scope-other/test.swift",
                          "%2e%2e%2fscope-other/test.swift",".hidden",".ssh/config","~/.ssh/id_rsa","link.swift",
                          "dir/test.swift","file://remote/path.txt","javascript:open('bad')","//remote/home/file.txt",
                          "https://example.org/file.txt","data:abc","missing.swift"] {
            precondition(TranscriptFile.parse(forbidden)?.resolve(in:base) == nil,forbidden)
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        try await externalLinks(root:base.resolvingSymlinksInPath(),other:neighbor.resolvingSymlinksInPath())
        let window = NSWindow(contentRect:NSRect(x:-9000,y:-9000,width:440,height:400),
                              styleMask:.borderless,backing:.buffered,defer:false)
        let quote = TranscriptQuote.draft("请给我看完整的修改。",replyingTo:"已核对示例文件。",by:"Codex",english:false)
        let sampleUI = VStack(alignment:.leading,spacing:14) {
            TranscriptUserText(text:quote)
                .padding(12).background(Color.blue.opacity(0.09),in:.rect(cornerRadius:14))
            WorkCodePanel(snippet:.init(language:"swift",code:"let count = 42"),
                          english:false, showPreview:false)
                .environment(\.transcriptQuote,{ _ in preconditionFailure("unexpected action") })
            TranscriptFiles(source:md,root:base,english:false)
        }.padding(18).frame(width:440).fixedSize(horizontal:false,vertical:true)
            .background(Color.white).environment(\.colorScheme,.light)
        let view = NSHostingView(rootView:sampleUI)
        window.contentView = view
        let initial = view.fittingSize
        for _ in 0..<50 {
            try await Task.sleep(for:.milliseconds(60))
            if view.fittingSize.height > initial.height { break }
        }
        let size = view.fittingSize
        window.setContentSize(size)
        view.layoutSubtreeIfNeeded()
        precondition(size.width == 440 && size.height > initial.height && !window.isVisible)
        let data = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:data)
        let output = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try data.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("quote-and-files.png"))
        print("PASS hidden window, code controls, quote and local files loaded",size)
        try fs.removeItem(at:sample)
        try fs.createSymbolicLink(at:sample,withDestinationURL:other)
        precondition(paths.allSatisfy { $0.resolve(in:base) == nil })
        precondition(TranscriptFile.candidates(in:String(repeating:"a",count:262145)+md).isEmpty)
        let many = (1...100).map { "[\($0)](doc\($0).swift)" }.joined(separator:" ")
        precondition(TranscriptFile.candidates(in:many).count == 40)
        print("PASS local paths, line anchor, URL encoding, dedup, size limits, outside scope, symlink changes")
    }

    private static func externalLinks(root:URL, other:URL) async throws {
        let fm = FileManager.default
        let allowed = HomeFileAccess { true }
        let blocked = HomeFileAccess { false }
        let remote = ChatRemoteContext(serverID:"mock",serverInstanceID:"test",workspacePath:"/mock")
        let file = other.appendingPathComponent("实习 计划(样例).txt")
        try Data("preview".utf8).write(to:file)
        let source = "[查看文件](\(file.absoluteString))"
        guard case .prose(let body,_) = WorkMarkdown(source).blocks.first?.content,
              let link = ChatRichParagraph.linkedText(body).1.first else { preconditionFailure("external Markdown link") }
        precondition(link.path == file.path && link.resolve(in:root) == nil)
        precondition(link.forClick(in:root,home:nil).resolve(in:root) == nil)
        precondition(link.forClick(in:root,home:blocked).resolve(in:root) == nil)
        precondition(link.forClick(in:root,home:allowed,remote:remote).clickedTarget == nil)
        let opened = link.forClick(in:root,home:allowed)
        precondition(opened.regular(in:root) == file && link.resolve(in:root) == nil)
        let page = try await DocumentWindow.load(file:opened,root:root,remote:nil,page:0,previous:nil)
        precondition(page.text == "preview")
        let exported = root.appendingPathComponent("exported.txt")
        try opened.export(in:root,to:exported)
        let bytes = try Data(contentsOf:exported)
        precondition(bytes == Data("preview".utf8))
        let previews = ChatPreviewWindows.shared
        precondition(previews.show(link,in:root,en:false,present:false) == nil)
        let win = previews.show(link,in:root,en:false,present:false,home:allowed)
        precondition(win?.representedURL == file && win?.isVisible == false)
        precondition(previews.show(link,in:root,en:true,present:false,home:blocked) == nil)
        win?.close()
        for name in ["认识实习(模板).doc","实习说明.docx","核对单.pdf","历史记录.md","图片.png","测试.zip"] {
            let url = other.appendingPathComponent(name)
            try Data().write(to:url)
            let ref = TranscriptFile.parse(url.path)!
            precondition(ref.resolve(in:root) == nil)
            precondition(ref.forClick(in:root,home:allowed).regular(in:root) == url)
        }
        let alias = other.appendingPathComponent("alias")
        try fm.createSymbolicLink(at:alias,withDestinationURL:other)
        let hidden = other.appendingPathComponent(".secret")
        try Data().write(to:hidden)
        for path in [alias.appendingPathComponent(file.lastPathComponent).path, hidden.path,
                     other.path+"/../scope-other/test.swift",other.path+"/missing.doc"] {
            let item = TranscriptFile(path:path,location:"")
            precondition(item.forClick(in:root,home:allowed).resolve(in:root) == nil)
        }
        try fm.moveItem(at:file,to:other.appendingPathComponent("moved.txt"))
        try Data("replacement".utf8).write(to:file)
        precondition(opened.resolve(in:root) == nil)
        try fm.removeItem(at:file)
        try fm.createSymbolicLink(at:file,withDestinationURL:exported)
        precondition(link.forClick(in:root,home:allowed).resolve(in:root) == nil)
        print("PASS explicit Home preview, export, hidden window, remote isolation, aliases and late file swap")
    }
}
