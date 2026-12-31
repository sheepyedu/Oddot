import AppKit
import Combine
import SwiftUI

private enum TranscriptSelectionKey: EnvironmentKey {
    static let defaultValue: TranscriptSelectionCoordinator? = nil
}
private enum TranscriptLinkKey: EnvironmentKey {
    static let defaultValue: ((URL) -> Void)? = nil
}
extension EnvironmentValues {
    var transcriptOpenLink: ((URL) -> Void)? {
        get { self[TranscriptLinkKey.self] }
        set { self[TranscriptLinkKey.self] = newValue }
    }
    var transcriptSelectionScope: TranscriptSelectionCoordinator? {
        get { self[TranscriptSelectionKey.self] }
        set { self[TranscriptSelectionKey.self] = newValue }
    }
}

/// One entry per loaded message, including rows outside the SwiftUI window.
/// The source is a copy-on-write String. Only copy/quote needs to parse unseen rows.
struct TranscriptTurn: Equatable {
    enum ID: Hashable {
        case message(UUID), live, voice, console(Int), desktop(Date, Bool), local(UUID)
    }
    enum Kind { case user, reply, plain }
    let id: ID
    let text: String
    let kind: Kind

    init(_ id: ID, _ text: String, _ kind: Kind) {
        self.id = id
        self.text = text
        self.kind = kind
    }

    init(_ line: WorkLine) {
        self.init(.message(line.id), line.text, line.peer != nil ? .plain : (line.mine ? .user : .reply))
    }

    func segments(english: Bool) -> [(TranscriptSegment, String)] {
        func segment(_ block: Int, _ text: String) -> (TranscriptSegment, String) {
            (.init(turn: id, block: block), text)
        }
        switch kind {
        case .plain: return [segment(0, text)]
        case .user:
            guard let quote = TranscriptQuote.split(text) else { return [segment(0, text)] }
            return [segment(0, quote.excerpt)] + (quote.rest.isEmpty ? [] : [segment(1, quote.rest)])
        case .reply:
            var result = [(TranscriptSegment, String)]()
            for run in TranscriptBlocks.group(WorkMarkdown(text).blocks) {
                switch run.content[0].content {
                case .table(let table):
                    for (row, cells) in table.rows.enumerated() {
                        for (column, value) in cells.enumerated() {
                            let cell = TranscriptSegment.Cell(row: row, column: column)
                            result.append((.init(turn: id, block: run.id, cell: cell), Self.plain(value)))
                        }
                    }
                case .literal(let value): result.append(segment(run.id, value))
                case .snippet(let code):
                    result.append(segment(run.id, code.code.last == "\n" ? String(code.code.dropLast()) : code.code))
                default:
                    let lines = run.content.map { block -> String in
                        guard case .prose(let value, _) = block.content else { return "" }
                        let title = block.nest.callout.map { $0.title(english) + "\n" } ?? ""
                        return title + block.nest.plainMarker + Self.plain(value)
                    }
                    result.append(segment(run.id, lines.joined(separator: "\n")))
                }
            }
            return result
        }
    }

    static func plain(_ text: AttributedString) -> String {
        text.runs.map { run in
            let value = String(text[run.range].characters)
            return run[ChatImageSource.self] != nil && value.hasPrefix("▧ ") ? String(value.dropFirst(2)) : value
        }.joined()
    }
}

extension WorkMarkdown.Nest {
    var plainMarker: String {
        switch marker {
        case .bullet: return depth > 1 ? "◦ " : "• "
        case .ordinal(let n): return "\(n). "
        case .task(let done): return done ? "☑︎ " : "○ "
        default: return ""
        }
    }
}

struct TranscriptSegment: Hashable {
    struct Cell: Hashable {
        let row: Int
        let column: Int
    }
    let turn: TranscriptTurn.ID
    var block = 0
    var cell: Cell?
    var position: (Int, Int, Int) { (block, cell?.row ?? 0, cell?.column ?? 0) }

    func separator(after previous: Self) -> String {
        if turn == previous.turn, block == previous.block, let cell, let prior = previous.cell {
            return cell.row == prior.row ? "\t" : "\n"
        }
        return "\n\n"
    }
}

private enum TranscriptTurnKey: EnvironmentKey { static let defaultValue: TranscriptTurn.ID? = nil }
private enum TranscriptBlockKey: EnvironmentKey { static let defaultValue = 0 }
private enum TranscriptCellKey: EnvironmentKey { static let defaultValue: TranscriptSegment.Cell? = nil }
private enum MixedQuoteKey: EnvironmentKey { static let defaultValue: ((String) -> Void)? = nil }
extension EnvironmentValues {
    var transcriptTurn: TranscriptTurn.ID? {
        get { self[TranscriptTurnKey.self] }
        set { self[TranscriptTurnKey.self] = newValue }
    }
    var transcriptBlock: Int {
        get { self[TranscriptBlockKey.self] }
        set { self[TranscriptBlockKey.self] = newValue }
    }
    var transcriptCell: TranscriptSegment.Cell? {
        get { self[TranscriptCellKey.self] }
        set { self[TranscriptCellKey.self] = newValue }
    }
    var transcriptMixedQuote: ((String) -> Void)? {
        get { self[MixedQuoteKey.self] }
        set { self[MixedQuoteKey.self] = newValue }
    }
}

private struct TranscriptScope: ViewModifier {
    @StateObject private var scope = TranscriptSelectionCoordinator()
    let turns: [TranscriptTurn]
    let mixedQuote: ((String) -> Void)?
    func body(content: Content) -> some View {
        content.environment(\.transcriptSelectionScope, scope)
            .environment(\.transcriptMixedQuote, mixedQuote)
            .onChange(of: turns, initial: true) { _, next in scope.setDocument(next) }
            .onDisappear { scope.clear() }
    }
}
extension View {
    func transcriptSelection(_ turns: [TranscriptTurn] = [], mixedQuote: ((String) -> Void)? = nil) -> some View {
        modifier(TranscriptScope(turns: turns, mixedQuote: mixedQuote))
    }
}

/// A clip-view scroll does not produce SwiftUI's wheel-driven interaction
/// phase. Reuse OlderMessages' existing anchored prepend when a drag reaches it.
struct TranscriptHistoryBoundary: View {
    @Environment(\.transcriptSelectionScope) private var scope
    let offset: Int
    let en: Bool
    let autoLoad: Bool
    let load: () -> Void

    var body: some View {
        let button = OlderMessages(offset: offset, en: en, autoLoad: autoLoad, load: load)
        if let scope {
            button.onReceive(scope.reachedTop) { [weak scope] _ in
                load()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak scope] in
                    scope?.continueDrag()
                }
            }
        } else { button }
    }
}

/// Endpoints use UTF-16 offsets (the same units as TextKit). Preserve text
/// on either side of a replacement. Link completion can remove a leading
/// bracket *and* append a suffix in one frame, so also match surviving text
/// inside the changed interval. Never silently select a neighbouring word.
private struct TranscriptEdit {
    let old: NSString
    let new: NSString
    let prefix: Int
    let oldTail: Int
    let newTail: Int

    init(_ before: String, _ after: String) {
        old = before as NSString
        new = after as NSString
        var leading = 0, trailing = 0
        let limit = min(old.length, new.length)
        while leading < limit && old.character(at: leading) == new.character(at: leading) { leading += 1 }
        while trailing < limit - leading &&
                old.character(at: old.length - 1 - trailing) == new.character(at: new.length - 1 - trailing) {
            trailing += 1
        }
        prefix = leading
        oldTail = old.length - trailing
        newTail = new.length - trailing
    }

    func map(_ range: NSRange) -> NSRange {
        let end = NSMaxRange(range)
        if end <= prefix { return range }
        if range.location >= oldTail {
            return NSRange(location: range.location + newTail - oldTail, length: range.length)
        }
        let sample = range.length > 0 ? range :
            NSRange(location: range.location, length: min(32, old.length - range.location))
        if sample.length > 0 {
            let searchStart = min(range.location, prefix)
            let searchEnd = min(new.length, newTail + max(0, end - oldTail))
            let search = NSRange(location: searchStart, length: max(0, searchEnd - searchStart))
            let match = new.range(of: old.substring(with: sample), options: .literal, range: search)
            if match.location != NSNotFound { return NSRange(location: match.location, length: range.length) }
        }
        // Only retain the part that is provably unchanged. Walk whole
        // composed sequences if the edit splits an emoji or combining mark.
        if range.location < prefix {
            let last = prefix < new.length ? new.rangeOfComposedCharacterSequence(at: prefix).location : prefix
            return NSRange(location: range.location, length: max(0, last - range.location))
        }
        if end > oldTail {
            let left = newTail > 0 ? NSMaxRange(new.rangeOfComposedCharacterSequence(at: newTail - 1)) : 0
            return NSRange(location: left, length: max(0, end + newTail - oldTail - left))
        }
        let start = prefix < new.length ? new.rangeOfComposedCharacterSequence(at: prefix).location : prefix
        return NSRange(location: start, length: 0)
    }
}

/// A drag belongs to the document, not the recycled NSTextView that
/// received mouseDown. Physical views are weak projections of this range.
@MainActor final class TranscriptSelectionCoordinator: ObservableObject {
    private static let documents = NSMapTable<NSView, TranscriptSelectionCoordinator>.weakToWeakObjects()
    static func inDocument(_ document: NSView) -> TranscriptSelectionCoordinator {
        if let existing = documents.object(forKey: document) { return existing }
        let scope = TranscriptSelectionCoordinator()
        documents.setObject(scope, forKey: document)
        return scope
    }

    private struct Point {
        let key: TranscriptSegment
        var offset: Int
    }
    private struct Row {
        let view: TranscriptTextView
        let frame: NSRect
    }
    private var turns: [TranscriptTurn] = []
    private var ranks: [TranscriptTurn.ID: Int] = [:]
    private var localRanks: [TranscriptSegment: Int] = [:]
    private var logical = false
    private var anchor: Point?
    private var focus: Point?
    private var entireDocument = false
    private var english = false
    // Only the two endpoints need exact TextKit offsets after recycling.
    private var detached: [TranscriptSegment: NSAttributedString] = [:]
    private let members = NSHashTable<TranscriptTextView>.weakObjects()
    private weak var window: NSWindow?
    private weak var scroll: NSScrollView?
    private weak var owner: TranscriptTextView?
    private var pointer: NSPoint?
    private var timer: Timer?
    private var monitor: Any?
    private var lossObservers: [NSObjectProtocol] = []
    private let pasteboard: NSPasteboard
    private(set) var isApplyingProgrammaticSelection = false
    fileprivate let reachedTop = PassthroughSubject<Void, Never>()
    // Menu validation runs repeatedly on the main thread, including during
    // drag. Do not parse offscreen Markdown or construct clipboard payloads.
    var hasSelection: Bool {
        guard let anchor, let focus else { return false }
        return entireDocument || anchor.key != focus.key || anchor.offset != focus.offset
    }

    var isAutoScrolling: Bool { timer?.isValid == true }

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    deinit {
        timer?.invalidate()
        if let monitor { NSEvent.removeMonitor(monitor) }
        for token in lossObservers { NotificationCenter.default.removeObserver(token) }
    }

    func setDocument(_ next: [TranscriptTurn]) {
        turns = next
        ranks.removeAll(keepingCapacity: true)
        for (i, turn) in next.enumerated() { ranks[turn.id] = i }
        guard logical, let anchor, let focus else { return }
        guard ranks[anchor.key.turn] != nil, ranks[focus.key.turn] != nil else { clear(); return }
        synchronize()
    }

    private func programmatic(_ change: () -> Void) {
        let old = isApplyingProgrammaticSelection
        isApplyingProgrammaticSelection = true
        defer { isApplyingProgrammaticSelection = old }
        change()
    }

    func register(_ view: TranscriptTextView) {
        members.add(view)
        restore(view)
    }

    func unregister(_ view: TranscriptTextView) {
        let key = view.segment
        let participates = sameDocument(view) || view.window == nil
        let endpoint = key == anchor?.key || key == focus?.key
        if logical && endpoint && participates, let text = view.textStorage {
            detached[key] = text.copy() as? NSAttributedString
        }
        members.remove(view)
        programmatic { view.setSelectedRange(.init(location: 0, length: 0)) }
        if owner === view {
            // A visible row being replaced or removed is a lost gesture.
            // Only a recycled, offscreen row can hand a drag to the document.
            let point = view.window == nil || view.clippedFrame.isEmpty ? pointer : nil
            endDrag()
            owner = nil
            if logical, let window, scroll?.window === window {
                // Transfer event tracking to the document when LazyVStack
                // removes the original responder during a long scroll.
                if let point, !rows(visibleOnly: true).isEmpty { drag(to: point) }
                DispatchQueue.main.async { [weak self] in self?.adoptResponder() }
            } else { clear() }
        } else if !logical && endpoint { clear() }
    }

    func didResign(_ view: TranscriptTextView) {
        guard let window, owner === view, (window.firstResponder as? TranscriptTextView)?.scope !== self else { return }
        if logical, pointer != nil || view.visibleRect.isEmpty || view.isHiddenOrHasHiddenAncestor,
           !(window.firstResponder is NSTextView), !(window.firstResponder is NSControl) {
            // AppKit drops focus as soon as the row leaves the clip, before
            // SwiftUI actually recycles it. This is not a click in the editor.
            owner = nil
            adoptResponder()
        } else { clear() }
    }

    private func adoptResponder() {
        guard logical, anchor != nil, owner == nil, let window, scroll?.window === window,
              !(window.firstResponder is NSControl) else { return }
        if let editor = window.firstResponder as? NSTextView, !(editor is TranscriptTextView) { return }
        let visible = rows(visibleOnly: true).filter { !$0.view.projection }
        guard !visible.isEmpty else { return }
        let next = visible[visible.count / 2].view
        programmatic { window.makeFirstResponder(next) }
        owner = next
        synchronize()
    }

    private func sameDocument(_ view: TranscriptTextView) -> Bool {
        guard let window, view.window === window, !view.isHiddenOrHasHiddenAncestor,
              view.transcriptScroll === scroll else { return false }
        return !logical || ranks[view.segment.turn] != nil
    }

    private func rows(visibleOnly: Bool, ordered: Bool = true) -> [Row] {
        let candidates = members.allObjects.compactMap { view -> Row? in
            guard sameDocument(view) else { return nil }
            // visibleRect intersects every ancestor clip, including the
            // horizontal viewport of a long source line or a wide table.
            let frame = visibleOnly ? view.clippedFrame : view.convert(view.bounds, to: nil)
            guard !frame.isEmpty else { return nil }
            return Row(view: view, frame: frame)
        }
        // Hit testing only needs a nearest candidate, not sorted geometry.
        if !ordered { return candidates }
        return candidates.sorted {
            if $0.frame.maxY != $1.frame.maxY { return $0.frame.maxY > $1.frame.maxY }
            return $0.frame.minX < $1.frame.minX
        }
    }

    private func rank(_ key: TranscriptSegment) -> (Int, Int, Int, Int) {
        let part = key.position
        return (logical ? ranks[key.turn] ?? -1 : localRanks[key] ?? -1, part.0, part.1, part.2)
    }

    private var endpoints: (Point, Point)? {
        guard let anchor, let focus else { return nil }
        if rank(anchor.key) < rank(focus.key) || (anchor.key == focus.key && anchor.offset <= focus.offset) {
            return (anchor, focus)
        }
        return (focus, anchor)
    }

    private func range(_ key: TranscriptSegment, length: Int) -> NSRange? {
        guard let (low, high) = endpoints, rank(key).0 >= 0 else { return nil }
        if entireDocument { return NSRange(location: 0, length: length) }
        guard rank(low.key) <= rank(key), rank(key) <= rank(high.key) else { return nil }
        let start = low.key == key ? min(length, low.offset) : 0
        let end = high.key == key ? min(length, high.offset) : length
        return NSRange(location: start, length: max(0, end - start))
    }

    private func highlight(_ view: TranscriptTextView) {
        let selection = range(view.segment, length: view.visibleLength) ?? NSRange(location: 0, length: 0)
        if view.selectedRange() != selection {
            view.setSelectedRange(selection)
            if view.projection { view.needsDisplay = true }
        }
    }

    private func synchronize() {
        programmatic {
            for view in members.allObjects where sameDocument(view) { highlight(view) }
        }
    }

    func restore(_ view: TranscriptTextView) {
        guard anchor != nil, sameDocument(view) else { return }
        if view.previous != nil, let old = detached.removeValue(forKey: view.segment) {
            contentChanged(view, before: old.string)
        }
        programmatic { highlight(view) }
    }

    func contentChanged(_ view: TranscriptTextView, before: String) {
        let key = view.segment
        guard !entireDocument, sameDocument(view), let anchor, let focus,
              anchor.key == key || focus.key == key, before != view.string else { return }
        let edit = TranscriptEdit(before, view.string)
        let oldLength = before.utf16.count
        if anchor.key == focus.key {
            let a = min(oldLength, anchor.offset), b = min(oldLength, focus.offset)
            let mapped = edit.map(NSRange(location: min(a,b), length: abs(a-b)))
            self.anchor?.offset = a <= b ? mapped.location : NSMaxRange(mapped)
            self.focus?.offset = a <= b ? NSMaxRange(mapped) : mapped.location
        } else {
            let start = rank(anchor.key) < rank(focus.key)
            func map(_ point: Point, lower: Bool) -> Int {
                let offset = min(point.offset, oldLength)
                let slice = lower ? NSRange(location: offset, length: oldLength - offset)
                                  : NSRange(location: 0, length: offset)
                let mapped = edit.map(slice)
                return lower ? mapped.location : NSMaxRange(mapped)
            }
            if anchor.key == key { self.anchor?.offset = map(anchor, lower: start) }
            if focus.key == key { self.focus?.offset = map(focus, lower: !start) }
        }
    }

    func clear() {
        endDrag()
        anchor = nil
        focus = nil
        owner = nil
        window = nil
        scroll = nil
        logical = false
        entireDocument = false
        localRanks.removeAll()
        detached.removeAll()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        for token in lossObservers { NotificationCenter.default.removeObserver(token) }
        lossObservers.removeAll()
        programmatic {
            for view in members.allObjects where view.selectedRange().length > 0 {
                view.setSelectedRange(NSRange(location: 0, length: 0))
                if view.projection { view.needsDisplay = true }
            }
        }
    }

    func begin(_ view: TranscriptTextView, at position: Int) {
        clear()
        window = view.window
        scroll = view.transcriptScroll
        owner = view
        english = view.english
        logical = ranks[view.segment.turn] != nil
        if !logical {
            for (i, row) in rows(visibleOnly: false).enumerated() { localRanks[row.view.segment] = i }
        }
        anchor = Point(key: view.segment, offset: min(max(0, position), view.visibleLength))
        focus = anchor
        programmatic { highlight(view) }
        observeGesture()
    }

    private func observeGesture() {
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] notice in
                MainActor.assumeIsolated {
                    guard let self, name == NSApplication.didResignActiveNotification ||
                          notice.object as? NSWindow === self.window else { return }
                    self.endDrag()
                    for view in self.members.allObjects { view.cancelTracking() }
                }
            }
            lossObservers.append(token)
        }
        // Mouse events continue at the window after the starting view recycles.
        // Keyboard shortcuts always stay with the actual first responder.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                                                               .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseUp {
                if self.pointer != nil && event.window === self.window { self.update(at: event.locationInWindow) }
                self.endDrag()
                return event
            }
            if event.type == .leftMouseDragged {
                if self.pointer != nil && event.window === self.window {
                    self.drag(to: event.locationInWindow)
                }
                return event
            }
            if event.type == .rightMouseDown || !event.modifierFlags.intersection([.control, .shift]).isEmpty,
               let hit = event.window?.contentView?.hitTest(event.locationInWindow) as? TranscriptTextView,
               self.sameDocument(hit) { return event }
            self.clear()
            return event
        }
    }

    func nativeSelectionChanged(_ view: TranscriptTextView) {
        guard !isApplyingProgrammaticSelection, !view.updating, !view.projection,
              view.window != nil, pointer == nil else { return }
        let selected = NSIntersectionRange(view.selectedRange(), NSRange(location: 0, length: view.visibleLength))
        if sameDocument(view), selected == range(view.segment, length: view.visibleLength) { return }
        guard view.window?.firstResponder === view || selected.length > 0 else { return }
        // Native keyboard, double-click, triple-click and accessibility changes
        // supersede the previous document selection, including detached slices.
        begin(view, at: selected.location)
        focus?.offset = NSMaxRange(selected)
        synchronize()
    }

    func extend(to view: TranscriptTextView, at position: Int) {
        guard sameDocument(view), rank(view.segment).0 >= 0 else { return }
        let offset = min(max(0, position), view.visibleLength)
        // A local event monitor and the responder can see the very same drag.
        guard entireDocument || focus?.key != view.segment || focus?.offset != offset else { return }
        entireDocument = false
        focus = Point(key: view.segment, offset: offset)
        detached = detached.filter { $0.key == anchor?.key || $0.key == focus?.key }
        synchronize()
    }

    func selectAll(from view: TranscriptTextView) {
        begin(view, at: 0)
        entireDocument = true
        synchronize()
    }

    private func update(at point: NSPoint) {
        func distance(_ frame: NSRect) -> (CGFloat, CGFloat) {
            (max(0, frame.minY - point.y, point.y - frame.maxY),
             max(0, frame.minX - point.x, point.x - frame.maxX))
        }
        guard let row = rows(visibleOnly: true, ordered: false).min(by: {
            let lhs = distance($0.frame), rhs = distance($1.frame)
            return lhs == rhs ? rank($0.view.segment) < rank($1.view.segment) : lhs < rhs
        }) else { return }
        extend(to: row.view, at: row.view.insertion(at: point))
    }

    func drag(to point: NSPoint) {
        guard anchor != nil else { return }
        pointer = point
        update(at: point)
        guard timer == nil, let scroll, speed(in: scroll, at: point) != 0 else { return }
        let ticker = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let point = self.pointer, let scroll = self.scroll,
                      let window = self.window, scroll.window === window else {
                    timer.invalidate()
                    self?.endDrag()
                    return
                }
                let dy = self.speed(in: scroll, at: point)
                guard dy != 0 else { self.stopTimer(); return }
                let clip = scroll.contentView
                var target = clip.bounds
                target.origin.y += clip.isFlipped ? dy : -dy
                let origin = clip.constrainBoundsRect(target).origin
                guard origin != clip.bounds.origin else {
                    self.update(at: point)
                    self.stopTimer()
                    if dy < 0 && self.logical { self.reachedTop.send() }
                    return
                }
                clip.scroll(to: origin)
                scroll.reflectScrolledClipView(clip)
                self.update(at: point)
            }
        }
        timer = ticker
        RunLoop.main.add(ticker, forMode: .common)
    }

    private func speed(in scroll: NSScrollView, at point: NSPoint) -> CGFloat {
        let clip = scroll.contentView
        let rect = clip.convert(clip.bounds, to: nil)
        let edge = min(32, rect.height * 0.2)
        return min(18, max(0, rect.minY + edge - point.y) * 0.35)
            - min(18, max(0, point.y - rect.maxY + edge) * 0.35)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    fileprivate func continueDrag() {
        if let pointer, let window, scroll?.window === window { drag(to: pointer) }
    }

    func endDrag() {
        stopTimer()
        pointer = nil
    }

    /// Unmounted interior turns have no TextKit object. Render their plain
    /// projection lazily. Endpoints retain raw offsets and decorative ranges.
    private func materialize() -> (text: String, mixed: Bool) {
        guard let (first, last) = endpoints else { return ("", false) }
        // Keep ordinary native copy (including the live parser's current
        // frame) independent of the size and parse state of the whole reply.
        if !entireDocument, first.key == last.key {
            if let view = members.allObjects.first(where: { $0.segment == first.key && sameDocument($0) }) {
                return (view.selectedSlice ?? "", false)
            }
            if let snapshot = detached[first.key], let slice = range(first.key, length: snapshot.length) {
                return (snapshot.transcriptSlice(slice), false)
            }
        }
        var result = "", previous: TranscriptSegment?, mixed = false
        func append(_ key: TranscriptSegment, _ text: String) {
            guard !text.isEmpty || key.cell != nil else { return }
            if let prior = previous {
                result += key.separator(after: prior)
                if key.turn != prior.turn { mixed = true }
            }
            result += text
            previous = key
        }
        if !logical {
            for row in rows(visibleOnly: false) {
                let view = row.view
                guard range(view.segment, length: view.visibleLength) != nil else { continue }
                append(view.segment, view.selectedSlice ?? "")
            }
        } else {
            var mounted = [TranscriptSegment: TranscriptTextView]()
            for view in members.allObjects where sameDocument(view) { mounted[view.segment] = view }
            let low = entireDocument ? 0 : rank(first.key).0
            let high = entireDocument ? turns.count - 1 : rank(last.key).0
            guard low >= 0, high < turns.count, low <= high else { return ("", false) }
            for turn in turns[low...high] {
                for (key, text) in turn.segments(english: english) {
                    guard let span = range(key, length: text.utf16.count) else { continue }
                    if !entireDocument && (key == first.key || key == last.key), let view = mounted[key] {
                        append(key, view.selectedSlice ?? "")
                    } else if !entireDocument, let old = detached[key], let slice = range(key, length: old.length) {
                        append(key, old.transcriptSlice(slice))
                    } else {
                        append(key, (text as NSString).substring(with: span))
                    }
                }
            }
        }
        return (result, mixed)
    }

    var selectedText: String { materialize().text }

    func quoteSelection(from view: TranscriptTextView) {
        let selection = materialize()
        guard !selection.text.isEmpty else { return }
        if selection.mixed, let neutral = view.mixedQuote { neutral(selection.text) }
        else { view.quote?(selection.text) }
    }

    @discardableResult
    func copySelection() -> Bool {
        let value = selectedText
        guard !value.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(value, forType: .string)
    }
}

private extension NSAttributedString {
    func transcriptSlice(_ range: NSRange) -> String {
        let result = NSMutableString(string: (string as NSString).substring(with: range))
        enumerateAttribute(.copyReplacement, in: range, options: .reverse) { value, span, _ in
            if let value = value as? String {
                result.replaceCharacters(in: NSRange(location: span.location - range.location, length: span.length), with: value)
            }
        }
        return result as String
    }
}

private extension NSAttributedString.Key {
    static let quoteBar = Self("Oddot.quoteBar")
    static let codePill = Self("Oddot.codePill")
    static let divider = Self("Oddot.divider")
    static let copyReplacement = Self("Oddot.copyReplacement")
}

/// Use the same TextKit 1 layout manager for measurement, painting and hit
/// testing. NSTextView's private mouseDown tracking loop consumes drag events,
/// so track character drags here and leave word/paragraph gestures to AppKit.
@MainActor final class TranscriptTextView: NSTextView, NSTextViewDelegate {
    private let localID = TranscriptTurn.ID.local(UUID())
    private(set) lazy var segment = TranscriptSegment(turn: localID)
    fileprivate var updating = false
    fileprivate var projection = false
    var mixedQuote: ((String) -> Void)?
    private(set) var scope: TranscriptSelectionCoordinator?
    private var explicitScope: TranscriptSelectionCoordinator?
    var onOpenLink: ((URL) -> Void)?
    var quote: ((String) -> Void)?
    var english = false
    fileprivate var palette = Aizuri.current
    fileprivate var top: CGFloat = 0
    fileprivate var bottom: CGFloat = 0
    fileprivate var naturalWidth = false
    fileprivate var fillsWidth = false
    fileprivate var previous: TranscriptContent?
    fileprivate var blockOffsets: [Int] = []
    private var down: NSPoint?
    private var dragged = false

    static func make() -> TranscriptTextView {
        let view = TranscriptTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.allowsUndo = false
        view.usesFindBar = false
        view.delegate = view
        return view
    }

    var transcriptScroll: NSScrollView? {
        var candidate = enclosingScrollView
        while let scroll = candidate, let outer = scroll.enclosingScrollView {
            if scroll.hasVerticalScroller || (!scroll.hasHorizontalScroller && scroll.contentSize.height > 0
                && (scroll.documentView?.bounds.height ?? 0) > scroll.contentSize.height + 1) {
                break
            }
            candidate = outer
        }
        return candidate
    }

    var clippedFrame: NSRect {
        var rect = convert(visibleRect.intersection(bounds), to: nil)
        var parent = superview
        while let ancestor = parent, !rect.isEmpty {
            if ancestor is NSClipView || ancestor.clipsToBounds {
                rect = rect.intersection(ancestor.convert(ancestor.bounds, to: nil))
            }
            parent = ancestor.superview
        }
        return rect
    }

    func identify(_ turn: TranscriptTurn.ID?, block: Int, cell: TranscriptSegment.Cell?) {
        let next = TranscriptSegment(turn: turn ?? localID, block: block, cell: cell)
        guard next != segment else { return }
        detach()
        segment = next
    }

    func bind(_ requested: TranscriptSelectionCoordinator?) {
        explicitScope = requested
        let document = transcriptScroll ?? window?.contentView
        let next = requested ?? document.map(TranscriptSelectionCoordinator.inDocument) ?? scope
            ?? TranscriptSelectionCoordinator()
        guard scope !== next else { return }
        scope?.unregister(self)
        scope = next
        next.register(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { detach() } else { bind(explicitScope) }
    }

    override func layout() {
        super.layout()
        // SwiftUI may mount a code scroller before attaching it to the outer
        // document. Resolve automatic scopes again once the hierarchy is laid out.
        if window != nil {
            if explicitScope == nil { bind(nil) }
            scope?.restore(self)
        }
    }

    func detach() {
        scope?.unregister(self)
        scope = nil
        cancelTracking()
    }

    func cancelTracking() {
        down = nil
        dragged = false
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        scope?.nativeSelectionChanged(self)
    }

    var visibleLength: Int {
        guard let storage = textStorage else { return 0 }
        guard let area = textContainer, area.maximumNumberOfLines > 0, let layout = layoutManager else {
            return storage.length
        }
        let glyphs = layout.glyphRange(for: area)
        guard glyphs.length > 0 else { return 0 }
        let truncated = layout.truncatedGlyphRange(inLineFragmentForGlyphAt: NSMaxRange(glyphs) - 1)
        if truncated.location < layout.numberOfGlyphs {
            return layout.characterIndexForGlyph(at: truncated.location)
        }
        return NSMaxRange(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
    }

    func insertion(at point: NSPoint) -> Int {
        let p = convert(point, from: nil)
        if projection { return p.y < bounds.midY ? 0 : visibleLength }
        if p.y < bounds.minY { return 0 }
        if p.y > bounds.maxY { return visibleLength }
        return min(visibleLength, characterIndexForInsertion(at: p))
    }

    var selectedSlice: String? {
        let range = NSIntersectionRange(selectedRange(), NSRange(location: 0, length: visibleLength))
        guard range.length > 0, let storage = textStorage else { return nil }
        return storage.transcriptSlice(range)
    }

    override func mouseDown(with event: NSEvent) {
        guard let scope, let window else { super.mouseDown(with: event); return }
        let p = event.locationInWindow
        let i = insertion(at: p)
        if event.modifierFlags.contains(.shift), window.firstResponder is TranscriptTextView,
           (window.firstResponder as? TranscriptTextView)?.scope === scope {
            scope.extend(to: self, at: i)
            down = p
            dragged = true
            return
        }
        window.makeFirstResponder(self)
        scope.begin(self, at: i)
        if event.clickCount > 1 || event.modifierFlags.contains(.option) {
            super.mouseDown(with: event)
            return
        }
        down = p
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down else { super.mouseDragged(with: event); return }
        let p = event.locationInWindow
        if !dragged && hypot(p.x - down.x, p.y - down.y) < 2 { return }
        dragged = true
        scope?.drag(to: p)
    }

    override func mouseUp(with event: NSEvent) {
        guard let down else { super.mouseUp(with: event); return }
        self.down = nil
        defer { scope?.endDrag() }
        if dragged { scope?.drag(to: event.locationInWindow); return }
        guard let layout = layoutManager, let area = textContainer, let storage = textStorage else { return }
        var p = convert(down, from: nil)
        p.x -= textContainerOrigin.x
        p.y -= textContainerOrigin.y
        let glyph = layout.glyphIndex(for: p, in: area)
        guard glyph < layout.numberOfGlyphs,
              layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: area).contains(p) else { return }
        let i = layout.characterIndexForGlyph(at: glyph)
        if i < storage.length, let link = storage.attribute(.link, at: i, effectiveRange: nil) {
            _ = textView(self, clickedOnLink: link, at: i)
        }
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        // Always consume the event, including malformed and unsupported links.
        if let url = link as? URL, WorkMarkdown.permitted(url) { onOpenLink?(url) }
        return true
    }

    override func selectAll(_ sender: Any?) {
        if let scope, window != nil { scope.selectAll(from: self) }
        else { setSelectedRange(NSRange(location: 0, length: visibleLength)) }
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        // A keyboard focus transfer to the composer need not involve a click.
        DispatchQueue.main.async { [weak self, weak scope] in
            guard let self, let scope, self.scope === scope else { return }
            scope.didResign(self)
        }
        return true
    }

    override func copy(_ sender: Any?) {
        if scope?.copySelection() != true, let text = selectedSlice {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let window, window.firstResponder === self, !isHiddenOrHasHiddenAncestor,
           event.modifierFlags.intersection([.control, .shift, .option, .command]) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": selectAll(nil); return true
            case "c": copy(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)), window?.firstResponder === self,
           selectedRange().length == 0, let scope { return scope.hasSelection }
        return super.validateUserInterfaceItem(item)
    }

    @objc private func quoteSelection(_ sender: Any?) {
        scope?.quoteSelection(from: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let i = insertion(at: event.locationInWindow)
        let range = selectedRange()
        if range.length == 0 || i < range.location || i > NSMaxRange(range) {
            window?.makeFirstResponder(self)
            scope?.begin(self, at: i)
            setSelectedRange(selectionRange(forProposedRange: NSRange(location: i, length: 0), granularity: .selectByWord))
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let hasText = selectedRange().length > 0
        let copy = menu.addItem(withTitle: english ? "Copy" : "复制", action: #selector(copy(_:)), keyEquivalent: "c")
        copy.target = self
        copy.isEnabled = hasText
        if quote != nil {
            let item = menu.addItem(withTitle: english ? "Quote selection" : "引用选中内容",
                                    action: #selector(quoteSelection(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = hasText
        }
        return menu
    }

    override var textContainerOrigin: NSPoint { NSPoint(x: 0, y: top) }
    override var acceptsFirstResponder: Bool { !projection && super.acceptsFirstResponder }
    override func hitTest(_ point: NSPoint) -> NSView? { projection ? nil : super.hitTest(point) }

    private func prepare(width: CGFloat) {
        guard let area = textContainer else { return }
        let size = NSSize(width: naturalWidth ? 1_000_000 : max(1, width), height: .greatestFiniteMagnitude)
        if area.containerSize != size { area.containerSize = size }
    }

    func measure(_ proposal: ProposedViewSize) -> CGSize {
        if projection { return proposal.replacingUnspecifiedDimensions() }
        guard let area = textContainer, let layout = layoutManager else { return .zero }
        let width = min(1_000_000, max(1, proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 560))
        prepare(width: width)
        layout.ensureLayout(for: area)
        let used = layout.usedRect(for: area)
        let height = ceil(max(used.maxY, layout.extraLineFragmentRect.maxY) + top + bottom)
        // usedRect covers the whole container for some AppKit line-break
        // modes. Measure laid-out glyphs for shrink-wrapped bubbles and code.
        var fit = CGFloat(1)
        if !fillsWidth {
            layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: area)) { _, line, _, _, _ in
                fit = max(fit, ceil(line.maxX))
            }
        }
        return .init(width: naturalWidth ? fit : (fillsWidth ? width : min(width, fit)), height: max(1, height))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != bounds.width
        super.setFrameSize(newSize)
        // TextKit calls setFrameSize with the old frame during measurement.
        // Reapplying that width here would leave layout one proposal behind.
        if changed { prepare(width: newSize.width) }
    }

    override func draw(_ dirtyRect: NSRect) {
        if projection {
            if selectedRange().length > 0 {
                NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35).setFill()
                bounds.fill()
            }
            return
        }
        // SwiftUI can ask for several proposed widths before deciding on a
        // frame, including probes after the last setFrameSize.
        prepare(width: bounds.width)
        if fillsWidth, let storage = textStorage, let layout = layoutManager, let area = textContainer {
            let rect = dirtyRect.offsetBy(dx: 0, dy: -top).insetBy(dx: -3, dy: -12)
            let glyphs = layout.glyphRange(forBoundingRect: rect, in: area)
            let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            for key: NSAttributedString.Key in [.quoteBar, .codePill, .divider] {
                storage.enumerateAttribute(key, in: visible) { value, range, _ in
                    guard let color = value as? NSColor else { return }
                    var entire = NSRange()
                    _ = storage.attribute(key, at: range.location, longestEffectiveRange: &entire,
                                          in: NSRange(location: 0, length: storage.length))
                    let span = layout.glyphRange(forCharacterRange: entire, actualCharacterRange: nil)
                    guard span.length > 0 else { return }
                    if key == .codePill {
                        layout.enumerateEnclosingRects(forGlyphRange: span,
                            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: area) { r, _ in
                            color.setFill()
                            NSBezierPath(roundedRect: r.offsetBy(dx: 0, dy: self.top).insetBy(dx: -1.5, dy: 0),
                                         xRadius: 3, yRadius: 3).fill()
                        }
                    } else {
                        let first = layout.lineFragmentUsedRect(forGlyphAt: span.location, effectiveRange: nil)
                        let last = layout.lineFragmentUsedRect(forGlyphAt: NSMaxRange(span)-1, effectiveRange: nil)
                        if key == .divider {
                            color.setFill()
                            NSRect(x: first.minX, y: floor(first.midY + self.top),
                                   width: max(0, self.bounds.width - first.minX * 2), height: 1).fill()
                        } else {
                            let box = NSRect(x: 0, y: first.minY + self.top - 10, width: self.bounds.width,
                                             height: last.maxY - first.minY + 20)
                            NSColor(self.palette.well).setFill()
                            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
                            color.setFill()
                            NSRect(x: 0, y: box.minY, width: 3, height: box.height).fill()
                        }
                    }
                }
            }
        }
        super.draw(dirtyRect)
    }
}

fileprivate struct TranscriptContent: Equatable {
    enum Body: Equatable {
        case plain(SelectablePlainTextView)
        case markdown(SelectableMarkdownTextView)
    }
    let body: Body
    let style: OddotStyle
    let dark: Bool
}

@MainActor private protocol TranscriptRepresentable: NSViewRepresentable where NSViewType == TranscriptTextView {
    var content: TranscriptContent.Body { get }
    var english: Bool { get }
}

extension TranscriptRepresentable {
    func makeNSView(context: Context) -> TranscriptTextView { TranscriptTextView.make() }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TranscriptTextView, context: Context) -> CGSize? {
        nsView.measure(proposal)
    }
    func updateNSView(_ view: TranscriptTextView, context: Context) {
        let env = context.environment
        view.updating = true
        defer {
            view.updating = false
            view.bind(env.transcriptSelectionScope)
            view.scope?.restore(view)
        }
        view.identify(env.transcriptTurn, block: env.transcriptBlock, cell: env.transcriptCell)
        view.quote = env.transcriptQuote
        view.mixedQuote = env.transcriptMixedQuote
        view.english = english
        view.onOpenLink = env.transcriptOpenLink
        let next = TranscriptContent(body: content, style: env.oddotStyle, dark: env.colorScheme == .dark)
        guard next != view.previous, let storage = view.textStorage else { return }
        let before = view.string
        view.palette = Aizuri.colors(for: next.style)
        view.linkTextAttributes = [.foregroundColor: NSColor(view.palette.accent), .underlineStyle: NSUnderlineStyle.single.rawValue]
        storage.beginEditing()
        switch next.body {
        case .plain(let plain):
            view.projection = plain.projection
            if plain.projection { view.setAccessibilityElement(false) }
            view.naturalWidth = !plain.wrapped
            view.textContainer?.maximumNumberOfLines = plain.lineLimit
            view.textContainer?.lineBreakMode = plain.lineLimit > 0 ? .byTruncatingTail : .byWordWrapping
            storage.setAttributedString(plain.attributed(dark: next.dark, palette: view.palette))
        case .markdown(let markdown):
            view.fillsWidth = true
            markdown.render(in: view, storage: storage, style: next.style)
        }
        storage.endEditing()
        view.previous = next
        view.scope?.contentChanged(view, before: before)
        view.invalidateIntrinsicContentSize()
        view.needsDisplay = true
    }
    static func dismantleNSView(_ view: TranscriptTextView, coordinator: ()) {
        view.detach()
        view.quote = nil
        view.mixedQuote = nil
        view.onOpenLink = nil
        view.delegate = nil
    }
}

struct SelectablePlainTextView: TranscriptRepresentable, Equatable {
    let text: String
    var english = OddotLanguage.english
    var size: CGFloat = 15
    var monospaced = false
    var color: Color?
    var wrapped = true
    var language: String?
    var lineLimit = 0
    var projection = false
    fileprivate var content: TranscriptContent.Body { .plain(self) }

    fileprivate func attributed(dark: Bool, palette: Aizuri.Colors) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = monospaced ? 4 : 3
        let font = monospaced ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
        let rich = NSMutableAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(color ?? palette.ink), .paragraphStyle: style
        ])
        if let language {
            let colored = WorkCodeColors.colorize(text, language: language, dark: dark)
            var offset = 0
            for run in colored.runs {
                let count = String(colored[run.range].characters).utf16.count
                if let ink = run.appKit.foregroundColor {
                    rich.addAttribute(.foregroundColor, value: ink, range: NSRange(location: offset, length: count))
                }
                offset += count
            }
        }
        return rich
    }
}

struct SelectableMarkdownTextView: TranscriptRepresentable, Equatable {
    let blocks: [WorkMarkdown.Block]
    let english: Bool
    var spacing: CGFloat = 11
    var cell: NSTextAlignment?
    var header = false
    fileprivate var content: TranscriptContent.Body { .markdown(self) }

    private func font(level: Int, bold: Bool, code: Bool) -> NSFont {
        if code { return .monospacedSystemFont(ofSize: 13, weight: bold ? .bold : .regular) }
        if cell != nil { return .monospacedDigitSystemFont(ofSize: 13, weight: bold ? .bold : (header ? .semibold : .regular)) }
        let size: CGFloat
        switch level {
        case 0: size = 14.5
        case 1: size = 22
        case 2: size = 18
        case 3: size = 16
        default: size = 14
        }
        return .systemFont(ofSize: size, weight: bold || level == 1 ? .bold : (level == 0 ? .regular : .semibold))
    }

    private func bar(_ tag: WorkMarkdown.Callout?, palette: Aizuri.Colors) -> NSColor {
        switch tag {
        case .note: NSColor(palette.lake)
        case .tip: NSColor(palette.jade)
        case .important: NSColor(palette.slate)
        case .warning: NSColor(palette.warning)
        case .caution: NSColor(palette.danger)
        case nil: NSColor(palette.accent)
        }
    }

    private func inline(_ value: AttributedString, level: Int, palette: Aizuri.Colors, style: OddotStyle,
                        into result: NSMutableAttributedString) {
        for run in value.runs {
            let intent = run.inlinePresentationIntent ?? []
            let code = run.backgroundColor != nil
            let face = font(level: level, bold: intent.contains(.stronglyEmphasized), code: code)
            var attributes: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: NSColor(palette.ink)]
            if intent.contains(.emphasized) {
                let italic = NSFontManager.shared.convert(face, toHaveTrait: .italicFontMask)
                if italic == face { attributes[.obliqueness] = 0.18 } else { attributes[.font] = italic }
            }
            if run.strikethroughStyle != nil { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if code {
                attributes[.codePill] = NSColor(style == .flow ? Color.indigo.opacity(0.08) : palette.selected.opacity(0.55))
            }
            if let url = run.link, WorkMarkdown.permitted(url) { attributes[.link] = url }
            result.append(NSAttributedString(string: String(value[run.range].characters), attributes: attributes))
        }
    }

    private func marker(_ nest: WorkMarkdown.Nest, paragraph: NSMutableParagraphStyle,
                        palette: Aizuri.Colors, into result: NSMutableAttributedString) {
        let indent = CGFloat(min(7, max(0, nest.depth - 1))) * 21 + (nest.quote ? 13 : 0)
        paragraph.firstLineHeadIndent = indent
        paragraph.headIndent = indent
        paragraph.tailIndent = nest.quote ? -13 : 0
        guard let marker = nest.marker else { return }
        var ink = palette.secondary
        var face = NSFont.systemFont(ofSize: 15, weight: .bold)
        let glyph: String
        switch marker {
        case .bullet: glyph = nest.depth > 1 ? "◦" : "•"
        case .ordinal(let n):
            glyph = "\(n)."
            face = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        case .task(let done):
            glyph = done ? "☑︎" : "○"
            ink = done ? palette.jade : palette.secondary
        case .continuation:
            paragraph.headIndent += 25
            paragraph.firstLineHeadIndent = paragraph.headIndent
            return
        }
        let label = NSAttributedString(string: glyph, attributes: [.font: face, .foregroundColor: NSColor(ink)])
        paragraph.headIndent += max(25, ceil(label.size().width) + 7)
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
        result.append(label)
        result.append(NSAttributedString(string: "\t", attributes: [.font: face, .copyReplacement: " "]))
    }

    fileprivate func render(in view: TranscriptTextView, storage: NSTextStorage, style: OddotStyle) {
        let palette = view.palette
        view.top = blocks.first?.nest.quote == true ? 10 : 0
        if let first = blocks.first, first.id > 0, case .prose(_, let level) = first.content, level > 0 {
            view.top += 7
        }
        view.bottom = blocks.last?.nest.quote == true ? 10 : 0
        // Rebuild only the changed tail. Offsets point before each block's
        // separator so that text previously selected in the prefix stays put.
        var start = 0
        if let old = view.previous, old.style == style, case .markdown(let prior) = old.body,
           prior.english == english, prior.spacing == spacing, prior.cell == cell, prior.header == header {
            while start < min(blocks.count, prior.blocks.count), blocks[start] == prior.blocks[start] { start += 1 }
        }
        let offset = start < view.blockOffsets.count ? view.blockOffsets[start] : storage.length
        view.blockOffsets.removeSubrange(start...)
        let result = NSMutableAttributedString()
        var accent = NSColor(palette.accent)
        if start > 0, blocks[start - 1].nest.quote, offset > 0,
           let color = storage.attribute(.quoteBar, at: offset - 1, effectiveRange: nil) as? NSColor {
            accent = color
        }
        for i in start..<blocks.count {
            let block = blocks[i], nest = block.nest
            let quotedBefore = i > 0 && blocks[i - 1].nest.quote
            let continues = quotedBefore && nest.quote && nest.callout == nil
            view.blockOffsets.append(offset + result.length)
            if i > 0 {
                // The newline belongs to the preceding paragraph, but must not
                // inherit a link, attachment or inline-code highlight.
                let prior = result.length > 0 ? result : storage
                let previous = prior.length > 0 ? prior.attribute(.paragraphStyle, at: prior.length-1, effectiveRange: nil) : nil
                var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]
                attributes[.paragraphStyle] = previous
                if continues { attributes[.quoteBar] = accent }
                result.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            let first = result.length
            if !continues { accent = bar(nest.callout, palette: palette) }
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = cell ?? .natural
            var before = i > 0 ? spacing : 0
            if !continues && i > 0 { before += (quotedBefore ? 10 : 0) + (nest.quote ? 10 : 0) }
            if i > 0, case .prose(_, let level) = block.content, level > 0 { before += 7 }
            if let tag = nest.callout {
                let title = NSMutableParagraphStyle()
                title.paragraphSpacingBefore = before
                title.headIndent = 13
                title.firstLineHeadIndent = 13
                let attachment = NSTextAttachment()
                let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
                    .applying(.init(paletteColors: [accent]))
                attachment.image = NSImage(systemSymbolName: tag.icon, accessibilityDescription: tag.title(english))?
                    .withSymbolConfiguration(config)
                attachment.bounds = NSRect(x: 0, y: -2, width: 15, height: 15)
                result.append(NSAttributedString(attachment: attachment))
                result.append(NSAttributedString(string: " " + tag.title(english) + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(palette.ink)
                ]))
                result.addAttribute(.copyReplacement, value: "", range: NSRange(location: first, length: 2))
                result.addAttribute(.paragraphStyle, value: title, range: NSRange(location: first, length: result.length-first))
                before = 5
            }
            let body = result.length
            marker(nest, paragraph: paragraph, palette: palette, into: result)
            switch block.content {
            case .prose(let text, let level):
                paragraph.headerLevel = level
                paragraph.lineSpacing = level > 0 || cell != nil ? 3 : 4.5
                inline(text, level: level, palette: palette, style: style, into: result)
            case .rule:
                result.append(NSAttributedString(string: "\u{200b}", attributes: [
                    .font: NSFont.systemFont(ofSize: 9), .divider: NSColor(palette.rule), .copyReplacement: ""
                ]))
            default: break
            }
            let range = NSRange(location: body, length: result.length - body)
            if range.length > 0 {
                let firstLine = NSIntersectionRange((result.string as NSString).paragraphRange(
                    for: NSRange(location: body, length: 0)), range)
                paragraph.paragraphSpacingBefore = before
                result.addAttribute(.paragraphStyle, value: paragraph, range: firstLine)
                if firstLine.length < range.length {
                    let rest = paragraph.mutableCopy() as! NSMutableParagraphStyle
                    rest.firstLineHeadIndent = rest.headIndent
                    rest.paragraphSpacingBefore = paragraph.lineSpacing
                    result.addAttribute(.paragraphStyle, value: rest,
                        range: NSRange(location: NSMaxRange(firstLine), length: range.length - firstLine.length))
                }
            }
            if nest.quote {
                result.addAttribute(.quoteBar, value: accent, range: NSRange(location: first, length: result.length - first))
            }
        }
        storage.replaceCharacters(in: NSRange(location: offset, length: storage.length - offset), with: result)
    }
}
