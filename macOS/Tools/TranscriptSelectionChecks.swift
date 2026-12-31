import AppKit
import SwiftUI

/// Build in the same isolated source set as WorkRenderingChecks, replacing
/// the app's @main with this file. No events or clipboard writes leave the fixture.
@main @MainActor enum TranscriptSelectionChecks {
    private static func views(in parent: NSView) -> [TranscriptTextView] {
        if let text = parent as? TranscriptTextView { return [text] }
        return parent.subviews.flatMap { views(in: $0) }
    }

    private static func host<V: View>(_ content: V, in window: NSWindow,
                                      width: CGFloat = 480, height: CGFloat = 700) async throws -> NSHostingView<V> {
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        window.setContentSize(NSSize(width: width, height: height))
        window.contentView = host
        window.orderBack(nil)
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(55))
        }
        return host
    }

    private static func point(_ index: Int, in text: TranscriptTextView) -> NSPoint {
        let layout = text.layoutManager!
        let glyph = layout.glyphIndexForCharacter(at: index)
        let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: text.textContainer!)
        return text.convert(NSPoint(x: rect.minX + 0.5, y: rect.midY + text.textContainerOrigin.y), to: nil)
    }

    private static func mouse(_ window: NSWindow, _ type: NSEvent.EventType, _ point: NSPoint,
                              flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
    }

    private static func key(_ value: String, in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: value, charactersIgnoringModifiers: value, isARepeat: false,
            keyCode: value == "c" ? 8 : 0)!
    }

    private static func markdown(_ window: NSWindow) async throws {
        let source = """
        # Heading

        First **bold** and *italic*, ~~old~~ and §item§.

        Second paragraph with enough words to wrap and a [link](https://example.org/guide).

        > Quoted text
        >
        > Another line

        - One
        - Two

        ---

        > [!TIP]
        > Keep this note.
        """.replacingOccurrences(of: "§", with: "\u{60}")
        let expected = "Heading\nFirst bold and italic, old and item.\nSecond paragraph with enough words to wrap and a link.\nQuoted text\nAnother line\n• One\n• Two\n\nTip\nKeep this note."
        for style in OddotStyle.allCases {
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let scope = TranscriptSelectionCoordinator()
                let root = WorkReply(source: source, english: true)
                    .environment(\.transcriptSelectionScope, scope).environment(\.oddotStyle, style)
                    .environment(\.colorScheme, dark ? .dark : .light).padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Aizuri.colors(for: style).paper)
                let fixture = try await host(root, in: window)
                let mounted = views(in: fixture)
                precondition(mounted.count == 1, "fragmented prose: \(mounted.count)")
                let view = mounted[0]
                precondition(!view.isEditable && view.isSelectable && view.scope === scope)
                precondition(view.onOpenLink != nil)
                view.selectAll(nil)
                precondition(scope.selectedText == expected, "\(scope.selectedText.debugDescription)")
                let original = view.bounds.height
                precondition((140...580).contains(original) && view.bounds.width <= 449, "\(view.frame)")
                for width in [260, 640] {
                    window.setContentSize(.init(width: width, height: 700))
                    try await Task.sleep(for: .milliseconds(80))
                    fixture.layoutSubtreeIfNeeded()
                    let used = view.layoutManager!.usedRect(for: view.textContainer!)
                    precondition(used.maxY + view.textContainerOrigin.y <= view.bounds.height + 1,
                                 "clipped \(used) in \(view.bounds)")
                    precondition(view.bounds.width <= CGFloat(width) - 31)
                    precondition(width == 260 ? view.bounds.height > original : view.bounds.height <= original,
                                 "resize \(width): \(view.bounds) initial height \(original)")
                    precondition(scope.selectedText == expected)
                }
                scope.clear()
                let rep = fixture.bitmapImageRepForCachingDisplay(in: fixture.bounds)!
                fixture.cacheDisplay(in: fixture.bounds, to: rep)
                if let folder = CommandLine.arguments.dropFirst().first {
                    let name = "\(style.rawValue)-\(dark ? "dark" : "light").png"
                    try rep.representation(using: .png, properties: [:])!.write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                }
                print("PASS", style.rawValue, dark ? "dark" : "light", "one text view, exact text, resize", original)
            }
        }
    }

    private static func turns(_ window: NSWindow) async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let scope = TranscriptSelectionCoordinator(pasteboard: board)
        var quote = ""
        let first = "User 👋 alpha"
        let prose = "Answer\nTwo paragraphs"
        let code = "let value = 123"
        let last = "next question"
        let root = ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                TranscriptUserText(text: first)
                Text("12:45 · Tool history")
                WorkReply(source: "## Answer\n\nTwo paragraphs\n\n~~~swift\n" + code + "\n~~~", english: true)
                Button("Fork") { preconditionFailure("drag activated chrome") }
                TranscriptUserText(text: last)
            }.padding(20)
        }.environment(\.transcriptSelectionScope, scope).environment(\.transcriptQuote, { quote = $0 })
        let fixture = try await host(root, in: window)
        let all = views(in: fixture)
        precondition(all.count == 4 && all.allSatisfy { $0.scope === scope }, "\(all.map(\.string))")
        func find(_ string: String) -> TranscriptTextView {
            guard let view = all.first(where: { $0.string == string }) else { preconditionFailure("\(all.map(\.string))") }
            return view
        }
        let user = find(first), reply = find(prose), program = find(code), next = find(last)
        let a = (first as NSString).range(of: "alpha").location, b = 4
        let start = point(a, in: user), end = point(b, in: next)
        let expected = "alpha\n\n" + prose + "\n\n" + code + "\n\nnext"
        precondition(user.insertion(at: start) == a && next.insertion(at: end) == b)
        window.sendEvent(mouse(window, .leftMouseDown, start))
        window.sendEvent(mouse(window, .leftMouseDragged, end))
        window.sendEvent(mouse(window, .leftMouseUp, end))
        precondition(user.selectedRange() == NSRange(location: a, length: 5), "\(user.selectedRange())")
        precondition(reply.selectedRange() == NSRange(location: 0, length: prose.utf16.count))
        precondition(program.selectedRange() == NSRange(location: 0, length: code.utf16.count))
        precondition(next.selectedRange() == NSRange(location: 0, length: b))
        precondition(scope.selectedText == expected, "\(scope.selectedText.debugDescription)")
        precondition(window.firstResponder === user && user.performKeyEquivalent(with: key("c", in: window)))
        precondition(board.string(forType: .string) == expected)
        let menu = reply.menu(for: mouse(window, .rightMouseDown, point(2, in: reply)))!
        precondition(menu.items.map(\.title) == ["Copy", "Quote selection"])
        board.clearContents()
        menu.performActionForItem(at: 0)
        precondition(board.string(forType: .string) == expected)
        menu.performActionForItem(at: 1)
        precondition(quote == expected)
        scope.begin(next, at: b)
        scope.extend(to: user, at: a)
        precondition(scope.selectedText == expected)
        scope.extend(to: program, at: 4)
        precondition(scope.selectedText == "value = 123\n\nnext" && user.selectedRange().length == 0)
        window.sendEvent(mouse(window, .leftMouseDown, start))
        window.sendEvent(mouse(window, .leftMouseUp, start))
        precondition(scope.selectedText.isEmpty && all.allSatisfy { $0.selectedRange().length == 0 })
        NSApp.sendEvent(mouse(window, .leftMouseDown, end, flags: .shift))
        NSApp.sendEvent(mouse(window, .leftMouseUp, end, flags: .shift))
        precondition(scope.selectedText == expected)
        if let folder = CommandLine.arguments.dropFirst().first {
            let rep = fixture.bitmapImageRepForCachingDisplay(in: fixture.bounds)!
            fixture.cacheDisplay(in: fixture.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("selection.png"))
        }
        let editor = WorkTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 44))
        fixture.addSubview(editor)
        editor.string = "draft"
        editor.selectAll(nil)
        precondition(window.makeFirstResponder(editor))
        precondition(!user.performKeyEquivalent(with: key("c", in: window)))
        precondition(editor.selectedRange().length == 5 && window.firstResponder === editor)
        try await Task.sleep(for: .milliseconds(30))
        precondition(scope.selectedText.isEmpty)
        editor.removeFromSuperview()
        precondition(window.makeFirstResponder(user))
        precondition(user.performKeyEquivalent(with: key("a", in: window)))
        precondition(scope.selectedText == first + "\n\n" + prose + "\n\n" + code + "\n\n" + last)
        let blank = NSPoint(x: window.contentView!.bounds.maxX - 10, y: 10)
        NSApp.sendEvent(mouse(window, .leftMouseDown, blank))
        NSApp.sendEvent(mouse(window, .leftMouseUp, blank))
        precondition(scope.selectedText.isEmpty)
        print("PASS mouse and Shift selection across turns, nested code, reverse drag, exact clipboard, quote, clear and composer focus")
    }

    private static func scrolling(_ window: NSWindow) async throws {
        let root = ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TranscriptUserText(text: "> Replying to Sender:\n> quote\n\nrequest")
                WorkReply(source: "| A | B |\n|---|---|\n| C | D |", english: true)
                WorkReply(source: "~~~swift\nlet longLine = " + String(repeating: "x", count: 120) + "\n~~~",
                          english: true)
                ForEach(1...24, id: \.self) { number in
                    SelectablePlainTextView(text: "Line \(number)")
                }
            }.padding(10)
        }
        let fixture = try await host(root, in: window, width: 400, height: 270)
        let all = views(in: fixture)
        let first = all.first { $0.string == "quote" }!
        let scope = first.scope!
        let program = all.first { $0.string.hasPrefix("let longLine") }!
        let scroll = first.transcriptScroll!
        precondition((400...2000).contains(program.bounds.width) && program.bounds.height < 40, "\(program.bounds)")
        for view in all {
            precondition(view.scope === scope && view.transcriptScroll === scroll,
                "\(view.string.prefix(18)) scope \(view.scope === scope), scroll \(view.transcriptScroll === scroll), nearest \(String(describing: view.enclosingScrollView?.bounds)), parent \(String(describing: view.enclosingScrollView?.enclosingScrollView?.bounds))")
        }
        scope.begin(first, at: 0)
        scope.extend(to: program, at: 3)
        precondition(scope.selectedText == "quote\n\nrequest\n\nA\n\nB\n\nC\n\nD\n\nlet", "\(scope.selectedText)")
        let clip = scroll.contentView
        let initial = clip.bounds.origin.y
        let frame = clip.convert(clip.bounds, to: nil)
        scope.drag(to: NSPoint(x: frame.midX, y: frame.minY + 1))
        try await Task.sleep(for: .milliseconds(350))
        scope.endDrag()
        let after = clip.bounds.origin.y
        precondition(abs(after - initial) > 10 && scope.selectedText.contains("Line 1"),
                     "scroll \(initial) -> \(after), \(scope.selectedText)")
        try await Task.sleep(for: .milliseconds(60))
        precondition(clip.bounds.origin.y == after)
        scope.drag(to: NSPoint(x: frame.midX, y: frame.maxY - 1))
        try await Task.sleep(for: .milliseconds(250))
        scope.endDrag()
        precondition(abs(clip.bounds.origin.y - initial) < abs(after - initial))
        scope.clear()
        print("PASS quote excerpt, table reading order, horizontal source, auto-scroll both directions and stop")
    }

    private static func surfaces(_ window: NSWindow) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selection-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = OddotStore(dataFolder: folder.appendingPathComponent("desktop"))
        let memory = MemoryStore(folder: folder.appendingPathComponent("memory"))
        let root = VStack {
            ScrollView {
                VStack(spacing: 12) {
                    ChatEntryView(item: Entry(user: true, text: "Home prompt"), quote: { _ in })
                    ChatEntryView(item: Entry(user: false, text: "Home response"), quote: { _ in })
                    VoiceLiveUserBubble(text: "Live speech")
                    VoiceRibbonBar(voice: app.voice)
                }
            }.transcriptSelection()
            ScrollView {
                VStack(spacing: 12) {
                    WorkBubble(row: WorkLine(mine: true, text: "Work prompt"), agent: .claude, quote: { _ in })
                    WorkBubble(row: WorkLine(mine: false, text: "Work response"), agent: .claude,
                               fork: { preconditionFailure("Unexpected fork") }, quote: { _ in })
                }
            }.transcriptSelection()
        }.environmentObject(app).environmentObject(memory)
        let fixture = try await host(root, in: window, width: 640, height: 800)
        let all = views(in: fixture)
        let home = all.first { $0.string == "Home prompt" }!
        let work = all.first { $0.string == "Work response" }!
        precondition(home.scope !== work.scope && home.quote != nil && work.quote != nil)
        home.selectAll(nil)
        precondition(home.scope!.selectedText == "Home prompt\n\nHome response\n\nLive speech", "\(home.scope!.selectedText)")
        work.selectAll(nil)
        precondition(work.scope!.selectedText == "Work prompt\n\nWork response")
        precondition(all.count == 5 && all.allSatisfy { $0.bounds.height > 5 && $0.bounds.height < 80 })
        print("PASS Home, live voice and Work bubbles share only their own scope, toolbar chrome excluded")
    }

    private static func links(_ window: NSWindow) async throws {
        var requests = [URL]()
        let link = URL(string: "https://example.org/guide")!
        let root = SelectableMarkdownTextView(blocks: WorkMarkdown("[Guide](\(link.absoluteString))").blocks, english: true)
            .environment(\.transcriptOpenLink, { requests.append($0) })
        let fixture = try await host(root, in: window)
        let view = views(in: fixture)[0]
        let p = point(2, in: view)
        window.sendEvent(mouse(window, .leftMouseDown, p))
        window.sendEvent(mouse(window, .leftMouseUp, p))
        precondition(requests == [link], "\(requests)")
        for invalid in ["file:///tmp/test", "javascript:void(0)", "https://user:secret@example.org/"] {
            precondition(view.textView(view, clickedOnLink: URL(string: invalid)!, at: 0))
        }
        precondition(requests == [link])
        print("PASS validated link click reaches confirmation handler once, unsafe links consumed")
    }

    private static func nativeSelection(_ window: NSWindow) async throws {
        let root = WorkReply(source: "First paragraph\n\nSecond paragraph", english: true)
        let fixture = try await host(root, in: window)
        let view = views(in: fixture)[0]
        let p = point(8, in: view)
        for count in [2, 3] {
            // NSTextView tracks these gestures synchronously in mouseDown.
            NSApp.postEvent(mouse(window, .leftMouseUp, p, clicks: count), atStart: true)
            window.sendEvent(mouse(window, .leftMouseDown, p, clicks: count))
            let selected = view.selectedSlice?.trimmingCharacters(in: .newlines)
            precondition(selected == (count == 2 ? "paragraph" : "First paragraph"), "\(String(describing: selected))")
        }
        print("PASS native double-click word and triple-click paragraph")
    }

    private static func release(_ window: NSWindow) async throws {
        weak var releasedView: TranscriptTextView?
        weak var releasedScope: TranscriptSelectionCoordinator?
        do {
            let fixture = try await host(TranscriptUserText(text: "test").transcriptSelection(), in: window)
            let view = views(in: fixture)[0]
            view.selectAll(nil)
            releasedView = view
            releasedScope = view.scope
            window.contentView = NSView()
        }
        for _ in 0..<20 where releasedView != nil || releasedScope != nil {
            try await Task.sleep(for: .milliseconds(30))
        }
        precondition(releasedView == nil && releasedScope == nil, "selection retained its document")
        print("PASS teardown releases text view and monitored scope")
    }

    private static func streaming(_ window: NSWindow) async throws {
        let first = "One 🐋\n\nTwo"
        let scope = TranscriptSelectionCoordinator()
        func root(_ source: String) -> some View {
            StreamText(text: source, english: true).environment(\.transcriptSelectionScope, scope)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        let fixture = try await host(root(first), in: window)
        let view = views(in: fixture)[0]
        scope.begin(view, at: 0)
        scope.extend(to: view, at: 6)
        precondition(scope.selectedText == "One 🐋")
        fixture.rootView = root(first + " extended\n\n> Third")
        try await Task.sleep(for: .milliseconds(300))
        fixture.layoutSubtreeIfNeeded()
        precondition(views(in: fixture).first === view && view.string.hasSuffix("Third"))
        precondition(scope.selectedText == "One 🐋")
        print("PASS streaming preserves text view identity and earlier UTF-16 selection")
    }

    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 480, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        defer { window.close() }
        try await markdown(window)
        try await turns(window)
        try await links(window)
        try await streaming(window)
        try await scrolling(window)
        try await surfaces(window)
        try await release(window)
        try await nativeSelection(window)
        print("PASS all transcript selection checks")
    }
}
