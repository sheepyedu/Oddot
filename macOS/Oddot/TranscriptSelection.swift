import AppKit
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

private struct TranscriptScope: ViewModifier {
    @StateObject private var scope = TranscriptSelectionCoordinator()
    func body(content: Content) -> some View {
        content.environment(\.transcriptSelectionScope, scope)
            .onDisappear { scope.clear() }
    }
}
extension View {
    func transcriptSelection() -> some View { modifier(TranscriptScope()) }
}

/// Views own their scope, never the reverse. No text, editor or window is kept
/// alive by a drag. All hit testing is in unflipped window coordinates, even
/// inside a flipped document or a nested horizontal code scroller.
@MainActor final class TranscriptSelectionCoordinator: ObservableObject {
    // Standalone replies (briefing, memory, file previews) can share a scroll
    // document without requiring a dependency on a particular chat model.
    private static let documents = NSMapTable<NSView, TranscriptSelectionCoordinator>.weakToWeakObjects()
    static func inDocument(_ scroll: NSView) -> TranscriptSelectionCoordinator {
        if let existing = documents.object(forKey: scroll) { return existing }
        let scope = TranscriptSelectionCoordinator()
        documents.setObject(scope, forKey: scroll)
        return scope
    }

    private let members = NSHashTable<TranscriptTextView>.weakObjects()
    private weak var anchor: TranscriptTextView?
    private var index = 0
    private var pointer: NSPoint?
    private var timer: Timer?
    private var monitor: Any?
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    deinit {
        timer?.invalidate()
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func register(_ view: TranscriptTextView) { members.add(view) }
    func unregister(_ view: TranscriptTextView) {
        if anchor === view { clear() }
        members.remove(view)
    }

    private struct Row {
        let view: TranscriptTextView
        let frame: NSRect
    }
    private var rows: [Row] {
        guard let window = anchor?.window else { return [] }
        return members.allObjects.compactMap { view -> Row? in
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor, !view.bounds.isEmpty else { return nil }
            return Row(view: view, frame: view.convert(view.bounds, to: nil))
        }.sorted {
            // Top-aligned table cells share a baseline even when they wrap.
            if $0.frame.maxY != $1.frame.maxY { return $0.frame.maxY > $1.frame.maxY }
            return $0.frame.minX < $1.frame.minX
        }
    }

    func clear() {
        endDrag()
        anchor = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        for view in members.allObjects where view.selectedRange().length > 0 {
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    func begin(_ view: TranscriptTextView, at position: Int) {
        clear()
        anchor = view
        index = min(max(0, position), view.visibleLength)
        view.setSelectedRange(NSRange(location: index, length: 0))
        // Observe only clicks, only while a selection exists. Never swallow an
        // event or monitor keyboard shortcuts in the rest of the application.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseUp { self.endDrag(); return event }
            let contextual = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
            if contextual || event.modifierFlags.contains(.shift) {
                if let hit = event.window?.contentView?.hitTest(event.locationInWindow) as? TranscriptTextView,
                   self.members.contains(hit) { return event }
            }
            self.clear()
            return event
        }
    }

    func extend(to view: TranscriptTextView, at position: Int) {
        apply(rows, to: view, at: position)
    }

    func selectAll(from view: TranscriptTextView) {
        begin(view, at: 0)
        let order = rows
        guard let first = order.first?.view, let last = order.last?.view else { return }
        anchor = first
        apply(order, to: last, at: last.visibleLength)
    }

    private func apply(_ order: [Row], to view: TranscriptTextView, at position: Int) {
        guard let first = order.firstIndex(where: { $0.view === anchor }),
              let last = order.firstIndex(where: { $0.view === view }) else { return }
        let lower = min(first, last), upper = max(first, last)
        let a = min(index, order[first].view.visibleLength)
        let b = min(max(0, position), view.visibleLength)
        let forward = first < last || (first == last && a <= b)
        for (i, row) in order.enumerated() {
            let start = i == lower ? (forward ? a : b) : 0
            let end = i == upper ? (forward ? b : a) : row.view.visibleLength
            let range = (lower...upper).contains(i)
                ? NSRange(location: start, length: end - start) : NSRange(location: 0, length: 0)
            if row.view.selectedRange() != range { row.view.setSelectedRange(range) }
        }
    }

    private func update(at point: NSPoint) {
        let order = rows
        // In the gap between two turns both bordering insertion positions
        // represent the same selection. Resolve overlapping cells by X as well.
        func distance(_ frame: NSRect) -> (CGFloat, CGFloat) {
            (max(0, frame.minY - point.y, point.y - frame.maxY),
             max(0, frame.minX - point.x, point.x - frame.maxX))
        }
        guard let row = order.min(by: { distance($0.frame) < distance($1.frame) }) else { return }
        apply(order, to: row.view, at: row.view.insertion(at: point))
    }

    func drag(to point: NSPoint) {
        pointer = point
        update(at: point)
        guard timer == nil, let scroll = anchor?.transcriptScroll, speed(in: scroll, at: point) != 0 else { return }
        let ticker = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let point = self.pointer, let scroll = self.anchor?.transcriptScroll else {
                    timer.invalidate()
                    return
                }
                let dy = self.speed(in: scroll, at: point)
                guard dy != 0 else { timer.invalidate(); self.timer = nil; return }
                let clip = scroll.contentView
                var target = clip.bounds
                target.origin.y += clip.isFlipped ? dy : -dy
                let origin = clip.constrainBoundsRect(target).origin
                guard origin != clip.bounds.origin else { return }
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

    func endDrag() {
        timer?.invalidate()
        timer = nil
        pointer = nil
    }

    var selectedText: String {
        rows.compactMap { $0.view.selectedSlice }.joined(separator: "\n\n")
    }

    @discardableResult
    func copySelection() -> Bool {
        let value = selectedText
        guard !value.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(value, forType: .string)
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
        if explicitScope == nil, window != nil { bind(nil) }
    }

    func detach() {
        scope?.unregister(self)
        scope = nil
        down = nil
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
        if p.y < bounds.minY { return 0 }
        if p.y > bounds.maxY { return visibleLength }
        return min(visibleLength, characterIndexForInsertion(at: p))
    }

    var selectedSlice: String? {
        let range = NSIntersectionRange(selectedRange(), NSRange(location: 0, length: visibleLength))
        guard range.length > 0, let storage = textStorage else { return nil }
        // Strip decorative attachments, preserve authored tabs and Unicode.
        let text = storage.mutableString.substring(with: range) as NSString
        let result = NSMutableString(string: text)
        storage.enumerateAttribute(.copyReplacement, in: range, options: .reverse) { value, span, _ in
            if let value = value as? String {
                result.replaceCharacters(in: NSRange(location: span.location - range.location, length: span.length), with: value)
            }
        }
        return result.length > 0 ? result as String : nil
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
            guard let self, let scope, self.scope === scope, let window = self.window else { return }
            if (window.firstResponder as? TranscriptTextView)?.scope !== scope { scope.clear() }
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
           selectedRange().length == 0, let scope { return !scope.selectedText.isEmpty }
        return super.validateUserInterfaceItem(item)
    }

    @objc private func quoteSelection(_ sender: Any?) {
        if let text = scope?.selectedText, !text.isEmpty { quote?(text) }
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

    private func prepare(width: CGFloat) {
        guard let area = textContainer else { return }
        let size = NSSize(width: naturalWidth ? 1_000_000 : max(1, width), height: .greatestFiniteMagnitude)
        if area.containerSize != size { area.containerSize = size }
    }

    func measure(_ proposal: ProposedViewSize) -> CGSize {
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
        view.bind(env.transcriptSelectionScope)
        view.quote = env.transcriptQuote
        view.english = english
        view.onOpenLink = env.transcriptOpenLink
        let next = TranscriptContent(body: content, style: env.oddotStyle, dark: env.colorScheme == .dark)
        guard next != view.previous, let storage = view.textStorage else { return }
        let selected = view.selectedRange()
        view.palette = Aizuri.colors(for: next.style)
        view.linkTextAttributes = [.foregroundColor: NSColor(view.palette.accent), .underlineStyle: NSUnderlineStyle.single.rawValue]
        storage.beginEditing()
        switch next.body {
        case .plain(let plain):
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
        let start = min(selected.location, storage.length)
        view.setSelectedRange(NSRange(location: start, length: min(selected.length, storage.length - start)))
        view.invalidateIntrinsicContentSize()
        view.needsDisplay = true
    }
    static func dismantleNSView(_ view: TranscriptTextView, coordinator: ()) {
        view.detach()
        view.quote = nil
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
            if case .prose(_, let level) = block.content, level > 0 && block.id > 0 {
                if i == 0 { view.top += 7 } else { before += 7 }
            }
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
