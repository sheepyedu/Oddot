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
        precondition(scope.selectedText == "quote\n\nrequest\n\nA\tB\nC\tD\n\nlet", "\(scope.selectedText)")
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
        let question = Entry(user: true, text: "Home prompt")
        let answer = Entry(user: false, text: "Home response")
        let request = WorkLine(mine: true, text: "Work prompt")
        let reply = WorkLine(mine: false, text: "Work response")
        let root = VStack {
            ScrollView {
                VStack(spacing: 12) {
                    ChatEntryView(item: question, quote: { _ in })
                    ChatEntryView(item: answer, quote: { _ in })
                    VoiceLiveUserBubble(text: "Live speech").environment(\.transcriptTurn, .voice)
                    VoiceRibbonBar(voice: app.voice)
                }
            }.transcriptSelection([TranscriptTurn(.message(question.id), question.text, .user),
                                    TranscriptTurn(.message(answer.id), answer.text, .reply),
                                    TranscriptTurn(.voice, "Live speech", .user)])
            ScrollView {
                VStack(spacing: 12) {
                    WorkBubble(row: request, agent: .claude, quote: { _ in })
                    WorkBubble(row: reply, agent: .claude,
                               fork: { preconditionFailure("Unexpected fork") }, quote: { _ in })
                }
            }.transcriptSelection([TranscriptTurn(request), TranscriptTurn(reply)])
        }.environmentObject(app).environmentObject(memory)
        let fixture = try await host(root, in: window, width: 640, height: 800)
        let all = views(in: fixture)
        let home = all.first { $0.string == "Home prompt" }!
        let work = all.first { $0.string == "Work response" }!
        precondition(home.scope !== work.scope && home.quote != nil && work.quote != nil)
        precondition(home.segment.turn == .message(question.id) && work.segment.turn == .message(reply.id))
        home.selectAll(nil)
        precondition(home.scope!.selectedText == "Home prompt\n\nHome response\n\nLive speech", "\(home.scope!.selectedText)")
        work.selectAll(nil)
        precondition(work.scope!.selectedText == "Work prompt\n\nWork response")
        precondition(all.count == 5 && all.allSatisfy { $0.bounds.height > 5 && $0.bounds.height < 80 })
        print("PASS Home, live voice and Work bubbles share only their own scope, toolbar chrome excluded")

        let session = WorkDesktopSession()
        session.selected = "desktop-test"
        let turn = WorkDesktopSession.Turn(id: UUID(), text: "Local prompt", reply: "Local response",
                                           ended: Date(), state: .received)
        session.turns[session.selected] = [turn]
        let prior = WorkLine(mine: true, text: "Older message")
        session.history[session.selected] = [prior]
        func desktop() -> some View {
            // DesktopWorkView reconstructs these WorkLines on every redraw.
            VStack {
                WorkBubble(row: prior, agent: .codex)
                WorkBubble(row: WorkLine(sentAt: turn.started, mine: true, text: turn.text), agent: .codex)
                WorkBubble(row: WorkLine(sentAt: turn.ended, mine: false, text: turn.reply!), agent: .codex)
            }.modifier(DesktopTranscriptScope(session: session)).environmentObject(app).environmentObject(memory)
        }
        let hostView = try await host(desktop(), in: window)
        let response = views(in: hostView).first { $0.string == turn.reply }!
        precondition(response.segment.turn == .desktop(turn.ended!, false))
        response.selectAll(nil)
        hostView.rootView = desktop()
        try await Task.sleep(for: .milliseconds(150))
        precondition(views(in: hostView).contains(where: { $0 === response }))
        precondition(response.scope?.selectedText == "Older message\n\nLocal prompt\n\nLocal response")
        print("PASS desktop redraw keeps local turn identity, selection and earlier history")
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
            let root = ScrollView {
                TranscriptUserText(text: "test")
                Color.clear.frame(height: 1200)
            }.transcriptSelection()
            let fixture = try await host(root, in: window)
            let view = views(in: fixture)[0]
            view.selectAll(nil)
            releasedView = view
            releasedScope = view.scope
            view.scope?.drag(to: NSPoint(x: 120, y: -5))
            precondition(view.scope?.isAutoScrolling == true)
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

    private static func virtualized(_ window: NSWindow) async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let scope = TranscriptSelectionCoordinator(pasteboard: board)
        let turns = (0..<80).map { i in
            TranscriptTurn(.message(UUID()), "Turn \(i) contents", .plain)
        }
        scope.setDocument(turns)
        let root = ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(turns, id: \.id) { turn in
                    SelectablePlainTextView(text: turn.text)
                        .environment(\.transcriptTurn, turn.id)
                        .frame(height: 32)
                }
            }
        }.environment(\.transcriptSelectionScope, scope)
        let fixture = try await host(root, in: window, width: 320, height: 185)
        let initial = views(in: fixture)
        precondition(initial.count < 40, "fixture must virtualize its rows")
        let first = initial.first { $0.string == turns[0].text }!
        let clip = first.transcriptScroll!.contentView
        let frame = clip.convert(clip.bounds, to: nil)
        precondition(window.makeFirstResponder(first))
        precondition(first.performKeyEquivalent(with: key("a", in: window)))
        precondition(first.performKeyEquivalent(with: key("c", in: window)))
        let whole = turns.map(\.text).joined(separator: "\n\n")
        precondition(board.string(forType: .string) == whole, "select all missed virtualized turns")
        let start = point(5, in: first)
        window.sendEvent(mouse(window, .leftMouseDown, start))
        let edge = NSPoint(x: frame.midX, y: frame.minY - 20)
        window.sendEvent(mouse(window, .leftMouseDragged, edge))
        precondition(scope.isAutoScrolling)
        for _ in 0..<120 {
            try await Task.sleep(for: .milliseconds(40))
            if views(in: fixture).contains(where: { $0.string == turns[79].text && !$0.visibleRect.isEmpty }) { break }
        }
        let bottom = views(in: fixture)
        guard let last = bottom.first(where: { $0.string == turns[79].text && !$0.visibleRect.isEmpty }) else {
            preconditionFailure("drag stopped at \(clip.bounds), \(bottom.map(\.string))")
        }
        // Some AppKit releases pin the first responder just outside the viewport.
        // Exercise the same recycling callback even on those releases.
        if first.scope === scope { first.detach() }
        let finish = point(7, in: last)
        NSApp.sendEvent(mouse(window, .leftMouseDragged, finish))
        NSApp.sendEvent(mouse(window, .leftMouseUp, finish))
        try await Task.sleep(for: .milliseconds(50))
        let expected = (["0 contents"] + turns[1..<79].map(\.text) + ["Turn 79"]).joined(separator: "\n\n")
        precondition(scope.selectedText == expected, "lost logical anchor: \(scope.selectedText.prefix(70))")
        guard let responder = window.firstResponder as? TranscriptTextView, responder.scope === scope else {
            preconditionFailure("no responder for virtualized Cmd+C: \(String(describing: window.firstResponder))")
        }
        precondition(responder.performKeyEquivalent(with: key("c", in: window)) && board.string(forType: .string) == expected)
        let center = NSPoint(x: clip.bounds.minX, y: 32 * 38)
        clip.scroll(to: center)
        try await Task.sleep(for: .milliseconds(180))
        let middle = views(in: fixture).first { $0.string == turns[40].text }!
        precondition(middle.selectedRange() == NSRange(location: 0, length: middle.string.utf16.count))
        middle.detach()
        precondition(middle.selectedRange().length == 0)
        let other = views(in: fixture).first { $0.string == turns[41].text }!
        scope.begin(other, at: 0)
        middle.bind(scope)
        precondition(middle.selectedRange().length == 0 && scope.selectedText.isEmpty)
        print("PASS 80 virtual rows: Cmd+A/C, offscreen drag anchor, exact slices, remount and stale-range cleanup")
    }

    private struct PagedTranscript: View {
        let turns: [TranscriptTurn]
        @State private var offset = TranscriptWindow.batch * 2

        var body: some View {
            let start = offset
            return ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if start > 0 {
                            TranscriptHistoryBoundary(offset: start, en: true, autoLoad: false) {
                                let previous = turns[start].id
                                offset = max(0, start - TranscriptWindow.batch)
                                DispatchQueue.main.async { proxy.scrollTo(previous, anchor: .top) }
                            }
                        }
                        ForEach(turns[start...], id: \.id) { turn in
                            SelectablePlainTextView(text: turn.text)
                                .environment(\.transcriptTurn, turn.id)
                                .frame(height: 32)
                        }
                    }
                }
            }.transcriptSelection(turns)
        }
    }

    private static func earlierPages(_ window: NSWindow) async throws {
        let turns = (0..<(TranscriptWindow.batch * 3)).map {
            TranscriptTurn(.message(UUID()), "Message \($0)", .plain)
        }
        let fixture = try await host(PagedTranscript(turns: turns), in: window, width: 330, height: 200)
        let row = 2 * TranscriptWindow.batch + 2
        let origin = views(in: fixture).first { $0.string == turns[row].text }!
        let clip = origin.transcriptScroll!.contentView
        let scope = origin.scope!
        let frame = clip.convert(clip.bounds, to: nil)
        let top = NSPoint(x: frame.midX, y: frame.maxY + 20)
        precondition(window.makeFirstResponder(origin))
        origin.selectAll(nil)
        precondition(scope.selectedText == turns.map(\.text).joined(separator: "\n\n"))
        scope.begin(origin, at: origin.visibleLength)
        scope.drag(to: top)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(40))
            if scope.selectedText.hasPrefix(turns[0].text) && !scope.isAutoScrolling { break }
        }
        scope.endDrag()
        precondition(scope.selectedText == turns[0...row].map(\.text).joined(separator: "\n\n"),
                     "history paging failed: \(scope.selectedText.prefix(60))")
        scope.clear()
        print("PASS upward auto-scroll prepends two history pages without losing the anchor")
    }

    private static func keyboardAndQuote(_ window: NSWindow) async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let scope = TranscriptSelectionCoordinator(pasteboard: board)
        let one = TranscriptTurn(.message(UUID()), "First", .user)
        let two = TranscriptTurn(.message(UUID()), "Another", .reply)
        scope.setDocument([one, two])
        var quoted = ""
        let root = VStack {
            TranscriptUserText(text: one.text).environment(\.transcriptTurn, one.id)
            WorkReply(source: two.text, english: true).environment(\.transcriptTurn, two.id)
        }
        .environment(\.transcriptSelectionScope, scope)
        .environment(\.transcriptQuote, { quoted = "Author " + $0 })
        .environment(\.transcriptMixedQuote, { quoted = TranscriptQuote.draft("", replyingTo: $0,
                                                                                by: "Conversation", english: true) })
        let fixture = try await host(root, in: window)
        let all = views(in: fixture)
        let first = all.first { $0.string == one.text }!, second = all.first { $0.string == two.text }!
        precondition(window.makeFirstResponder(first))
        scope.begin(first, at: 1)
        scope.extend(to: second, at: 7)
        let menu = first.menu(for: mouse(window, .rightMouseDown, point(2, in: first)))!
        menu.performActionForItem(at: 1)
        precondition(quoted == "> Replying to Conversation:\n> irst\n>\n> Another\n\n", quoted)
        first.moveLeft(nil)
        precondition(second.selectedRange().length == 0 && scope.selectedText.isEmpty,
                     "native collapse left stale ranges \(scope.selectedText)")
        first.moveRightAndModifySelection(nil)
        precondition(first.performKeyEquivalent(with: key("c", in: window)))
        precondition(board.string(forType: .string) == "i", "copy after native arrow \(scope.selectedText)")
        first.menu(for: mouse(window, .rightMouseDown, point(1, in: first)))!.performActionForItem(at: 1)
        precondition(quoted == "Author i")
        scope.clear()
        // These turns have never been mounted. Their text must be projected
        // exactly like a mounted user excerpt and rendered Markdown reply.
        let invisibleUser = TranscriptTurn(.message(UUID()), "> Replying to You:\n> earlier\n\nrequest", .user)
        let invisibleReply = TranscriptTurn(.message(UUID()),
            "## Heading\n\n- **item**\n\n~~~swift\nlet x = 3\n~~~\n\nMath $x$ ![graph](plot.png)", .reply)
        scope.setDocument([one, invisibleUser, invisibleReply, two])
        scope.begin(first, at: 1)
        scope.extend(to: second, at: 3)
        precondition(scope.copySelection())
        let expected = "irst\n\nearlier\n\nrequest\n\nHeading\n• item\n\nlet x = 3\n\nMath $x$ graph\n\nAno"
        precondition(board.string(forType: .string) == expected, scope.selectedText.debugDescription)
        scope.clear()
        print("PASS mixed quote attribution, native Left / Shift+Right / Cmd+C clears other views")
    }

    private static func nestedScroll(_ window: NSWindow) async throws {
        let scope = TranscriptSelectionCoordinator()
        let root = ScrollView {
            VStack(alignment: .leading) {
                SelectablePlainTextView(text: "Before log")
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(0..<14, id: \.self) { i in
                            SelectablePlainTextView(text: "INVISIBLE NESTED ROW \(i)")
                        }
                    }
                }.frame(height: 48)
                SelectablePlainTextView(text: "After log")
                Color.clear.frame(height: 500)
            }
        }.environment(\.transcriptSelectionScope, scope)
        let fixture = try await host(root, in: window, width: 360, height: 215)
        let all = views(in: fixture)
        let before = all.first { $0.string == "Before log" }!, after = all.first { $0.string == "After log" }!
        let log = all.first { $0.string == "INVISIBLE NESTED ROW 12" }!
        precondition(log.clippedFrame.isEmpty && log.transcriptScroll !== before.transcriptScroll,
                     "nested frame \(log.clippedFrame), visible \(log.visibleRect), scroll \(String(describing: log.transcriptScroll)), outer \(String(describing: before.transcriptScroll))")
        for reverse in [false, true] {
            scope.begin(reverse ? after : before, at: reverse ? after.visibleLength : 0)
            scope.drag(to: point(reverse ? 0 : 5, in: reverse ? before : after))
            scope.endDrag()
            precondition(scope.selectedText == (reverse ? "Before log\n\nAfter log" : "Before log\n\nAfter"))
            precondition(all.filter { $0.string.contains("NESTED") }.allSatisfy { $0.selectedRange().length == 0 })
        }
        let frame = before.transcriptScroll!.convert(before.transcriptScroll!.bounds, to: nil)
        let edge = NSPoint(x: frame.midX, y: frame.minY - 8)
        for reason in 0..<4 {
            scope.begin(before, at: 0)
            scope.drag(to: edge)
            precondition(scope.isAutoScrolling)
            switch reason {
            case 0: NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            case 1: NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
            case 2: NSApp.sendEvent(mouse(window, .leftMouseUp, edge))
            default: before.detach()
            }
            precondition(!scope.isAutoScrolling, "timer survived lost gesture \(reason)")
        }
        before.bind(scope)
        scope.setDocument([TranscriptTurn(before.segment.turn, before.string, .plain),
                           TranscriptTurn(after.segment.turn, after.string, .plain)])
        scope.begin(before, at: 0)
        scope.drag(to: edge)
        precondition(scope.isAutoScrolling)
        before.detach()
        precondition(!scope.isAutoScrolling, "visible logical owner was removed, not recycled")
        print("PASS clipped independent activity log excluded in both directions, mouse-up, resign and detach stop scrolling")
    }

    private static func edits(_ window: NSWindow) async throws {
        func content(_ source: String) -> some View {
            StreamText(text: source, english: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.transcriptTurn, .live)
                .transcriptSelection([TranscriptTurn(.live, source, .reply)])
        }
        for word in ["alpha", "🐋", "👩‍🔬"] {
            let fixture = try await host(content("[" + word), in: window)
            let view = views(in: fixture)[0]
            let scope = view.scope!
            scope.begin(view, at: 1)
            scope.drag(to: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.maxY + 1), to: nil))
            precondition(scope.selectedText == word)
            fixture.rootView = content("[\(word)](https://example.com) tail")
            try await Task.sleep(for: .milliseconds(200))
            precondition(views(in: fixture).first === view && view.string == word + " tail", view.string)
            precondition(view.selectedRange() == NSRange(location: 0, length: word.utf16.count) &&
                         scope.selectedText == word, "link repair shifted selection \(scope.selectedText)")
            scope.extend(to: view, at: view.visibleLength)
            precondition(scope.selectedText == word + " tail", "drag anchor did not move with the text")
            scope.endDrag()
        }
        let changes = try await host(SelectablePlainTextView(text: "keep abc end"), in: window)
        let text = views(in: changes)[0]
        text.scope!.begin(text, at: 5)
        text.scope!.extend(to: text, at: 8)
        changes.rootView = SelectablePlainTextView(text: "🌙 keep abc end")
        try await Task.sleep(for: .milliseconds(100))
        precondition(text.selectedSlice == "abc")
        changes.rootView = SelectablePlainTextView(text: "🌙 keep XYZ end")
        try await Task.sleep(for: .milliseconds(100))
        precondition(text.selectedRange().length == 0 && text.scope!.selectedText.isEmpty)
        func heading(_ tail: String) -> some View {
            let blocks: [WorkMarkdown.Block] = [
                .init(id: 3, nest: .init(), content: .prose(AttributedString("Heading"), level: 2)),
                .init(id: 4, nest: .init(), content: .prose(AttributedString(tail), level: 0))
            ]
            return SelectableMarkdownTextView(blocks: blocks, english: true)
        }
        let fixture = try await host(heading("old"), in: window)
        let view = views(in: fixture)[0]
        precondition(view.textContainerOrigin.y == 7)
        fixture.rootView = heading("longer new tail")
        try await Task.sleep(for: .milliseconds(100))
        precondition(view.string.hasSuffix("new tail") && view.textContainerOrigin.y == 7)
        print("PASS link completion remaps text, emoji and active anchor, tail edits keep heading inset")
    }

    private static func richAndTable(_ window: NSWindow) async throws {
        let text = """
        Before

        Equation $x^2 + y^2$ here.

        Picture ![diagram](example.png) and [report](file.pdf).

        | A | B | C |
        |---|---|---|
        | D |   | F |
        |   | H |   |

        After
        """
        let expected = "Before\n\nEquation $x^2 + y^2$ here.\n\nPicture diagram and report.\n\nA\tB\tC\nD\t\tF\n\tH\t\n\nAfter"
        let turn = TranscriptTurn(.message(UUID()), text, .reply)
        for modeled in [false, true] {
            let scope = TranscriptSelectionCoordinator()
            if modeled { scope.setDocument([turn]) }
            let fixture = try await host(WorkReply(source: text, english: true)
                .environment(\.transcriptTurn, turn.id).environment(\.transcriptSelectionScope, scope), in: window)
            let all = views(in: fixture)
            let start = all.first { $0.string == "Before" }!, end = all.first { $0.string == "After" }!
            scope.begin(start, at: 0)
            scope.extend(to: end, at: 5)
            precondition(scope.selectedText == expected, "rich/table \(scope.selectedText.debugDescription)")
            start.selectAll(nil)
            precondition(scope.selectedText == expected)
            scope.begin(all.first { $0.string == "B" }!, at: 0)
            scope.extend(to: all.first { $0.string == "F" }!, at: 1)
            precondition(scope.selectedText == "B\tC\nD\t\tF", scope.selectedText.debugDescription)
        }
        print("PASS rich/file alt text, math source, table TSV and empty cells, native and logical selection")
    }

    private struct MixedHistory: View {
        let values: [String]
        var body: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    TranscriptStack(count: values.count, spacing: 20) {
                        ForEach(values.indices, id: \.self) { n in
                            SelectablePlainTextView(text: values[n], english: false, size: 14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .environment(\.transcriptTurn, .console(n))
                        }
                        Color.clear.frame(height: 1).id("tail")
                    }.padding(.horizontal, 12)
                }.modifier(WorkScrollFollow(proxy: proxy, target: "tail", revision: values.count, en: true))
            }.transcriptSelection(values.indices.map { TranscriptTurn(.console($0), values[$0], .plain) })
        }
    }

    private static func mixedHeights(_ window: NSWindow) async throws {
        let values = (0..<24).map { i in
            String(repeating: "第\\(i)行 mixed height 🍀\\n", count: i < 12 ? 1 : 9) + "end"
        }
        let root = try await host(MixedHistory(values: values), in: window, width: 550, height: 396)
        guard let scroll = views(in: root).first?.transcriptScroll else {
            throw CocoaError(.coderValueNotFound)
        }
        let clip = scroll.contentView
        let total = scroll.documentView!.frame.height
        let extent = total - clip.bounds.height
        precondition(!scroll.hasVerticalScroller && extent > 0 && abs(clip.bounds.minY - extent) < 2)
        for fraction in [0.0, 0.1, 0.25, 0.5, 0.75, 1.0] {
            let offset = extent * fraction
            clip.scroll(to: .init(x: 0, y: offset))
            scroll.reflectScrolledClipView(clip)
            try await Task.sleep(for: .milliseconds(110))
            precondition(abs(clip.bounds.minY - offset) < 2 && abs(scroll.documentView!.frame.height - total) < 2)
        }
        print("PASS mixed paragraph heights, direct clip scrolling and single scroll indicator")
    }

    private static func reentrantProgress() async throws {
        let stream = ChatStream()
        let done = DispatchSemaphore(value: 0)
        stream.observe { [weak stream] tool in
            guard tool == .catalog, let stream, stream.snapshot.version > 0 else { return }
            done.signal()
        }
        DispatchQueue.global().async {
            stream.acp(["sessionUpdate": "tool_call", "toolCallId": "fixture",
                        "title": "memory_catalog", "status": "running"])
        }
        let completed = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: done.wait(timeout: .now() + 2) == .success)
            }
        }
        if !completed { throw CocoaError(.coderInvalidValue) }
        print("PASS a progress observer can read a coherent frame without locking up")
    }

    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 480, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        defer { window.close() }
        try await reentrantProgress()
        try await mixedHeights(window)
        try await markdown(window)
        try await turns(window)
        try await links(window)
        try await streaming(window)
        try await scrolling(window)
        try await surfaces(window)
        try await virtualized(window)
        try await earlierPages(window)
        try await keyboardAndQuote(window)
        try await nestedScroll(window)
        try await edits(window)
        try await richAndTable(window)
        try await release(window)
        try await nativeSelection(window)
        print("PASS all transcript selection checks")
    }
}
