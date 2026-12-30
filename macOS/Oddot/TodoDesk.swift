import SwiftUI

struct TodoDesk: View {
    @EnvironmentObject private var app: OddotStore
    @EnvironmentObject private var memories: MemoryStore

    var body: some View {
        // Keep the graph outside the planner observer. Typing into the assistant
        // should not re-index every visible person and project on each keypress.
        TodoWorkspace(planner: app.planner, index: TodoInspectionIndex(desk: app.desk, records: memories.allRecords))
    }
}
// A displayed action can represent several reminders. The projected row may
// stay identical when a different member changes while the alert is open.
struct TodoRemoval: Equatable {
    let item: JournalTodo
    private let members: [JournalTodo]
    private let pairs: [TaskPair]
    private let tasks: [MemoryRecord]

    init(_ item: JournalTodo, desk: PersonalDesk, records: [MemoryRecord]) {
        self.item = item
        members = desk.todos.filter { $0.id == item.id || (item.actionGroup != nil && $0.actionGroup == item.actionGroup) }
        let ids = Set(members.map(\.id))
        pairs = (desk.taskPairs ?? []).filter { ids.contains($0.todo) }
        let owners = Set(pairs.map(\.task))
        tasks = records.filter { owners.contains($0.id) }
    }

    func isCurrent(in desk: PersonalDesk, records: [MemoryRecord]) -> Bool {
        guard self == Self(item, desk: desk, records: records),
              members.contains(where: { $0.id == item.id && $0.actionGroup == item.actionGroup }) else { return false }
        let visible = Set(desk.chatTodos(in: records).map(\.id))
        return members.allSatisfy { visible.contains($0.id) }
    }
}

// Applied to the outgoing row only after a committed completion changes the
// visible IDs. Failed writes, opening details and unconfirmed suggestions stay put.
private struct TodoDeparture: AnimatableModifier {
    var progress: CGFloat
    let label: String
    let flow: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        let slide = min(1, p * 1.45)
        return content.hidden().overlay {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .trailing) {
                    if flow {
                        LinearGradient(colors: [Color.pink.opacity(0.72), .red, Color.pink],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    } else {
                        Color(red: 0.79, green: 0.25, blue: 0.16)
                    }
                    Label(label, systemImage: "checkmark.circle.fill")
                        .font(.callout.bold()).foregroundStyle(.white).padding(.trailing, 16)
                }
                .frame(width: width, height: geo.size.height)
                .mask(alignment: .trailing) { Rectangle().frame(width: width * slide) }
                .accessibilityHidden(true)
                content.frame(width: width, height: geo.size.height)
                    .offset(x: -width * slide)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: flow ? 12 : 8, style: .continuous))
        .opacity(Double(min(1, (1 - p) * 4)))
    }
}

private struct TodoWorkspace: View {
    @ObservedObject var planner:TodoPlanner
    let index: TodoInspectionIndex
    @EnvironmentObject private var app: OddotStore
    @EnvironmentObject private var memories: MemoryStore
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var filter = 0
    @State private var deleting: TodoRemoval?
    @State private var day = Date()
    @State private var listRequest = 0
    @State private var selection: TodoSelection?
    @State private var help = false

    var body: some View {
        let now = Date()
        let records = memories.records
        let open = TaskSync.visible(records, app.desk, at: now, finished: false)
        let done = TaskSync.visible(records, app.desk, at: now, finished: true)
        let today = open.filter { $0.due.map { Calendar.current.isDateInToday($0) || $0 < now } ?? false }
        let completed = done.filter { $0.finished.map { Calendar.current.isDateInToday($0) } ?? false }.count
        let displayed = filter == 2 ? done : filter == 1 ? today : open
        let current = filter == 3 ? nil : displayed.first { $0.id == selection?.id }
        let job = filter == 3 ? planner.jobs.first { $0.id == selection?.id } : nil
        let showing = current != nil || job != nil

        GeometryReader { size in
            // The full-width composer and picker remain usable even when the
            // list narrows. On a small canvas, use a trailing overlay instead.
            let overlay = size.size.width < 680 || size.size.height < 465 || planner.expanded
            let width = overlay ? min(398, size.size.width) : min(430, max(314, size.size.width * 0.40))
            ZStack(alignment: .trailing) {
                VStack(alignment: .leading, spacing: 13) {
                    header(completed)
                    TodoAssistantPanel(planner: planner).padding(.horizontal, 4)
                    filters(open: open.count, today: today.count, done: done.count)
                    HStack(alignment: .top, spacing: 12) {
                        if filter == 3 {
                            ScheduleRows(planner: planner, selected: job?.id, index: index) { job, section in
                                selection = TodoSelection(id: job.id, focus: section)
                            }
                        } else {
                            rows(displayed)
                                .overlay { if displayed.isEmpty { empty } }
                                .animation(reduce ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.32),
                                           value: done.map(\.id))
                        }
                        if showing && !overlay {
                            inspector(current, job).frame(width: width)
                        }
                    }
                }.disabled(overlay && showing).allowsHitTesting(!(overlay && showing)).accessibilityHidden(overlay && showing)
                if showing && overlay {
                    Aizuri.night.opacity(0.16).contentShape(Rectangle())
                        .onTapGesture { selection = nil }.accessibilityHidden(true)
                    inspector(current, job).frame(width: width)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(reduce ? nil : .easeInOut(duration: 0.17), value: showing)
            .onChange(of: showing) { _, visible in if !visible { selection = nil } }
        }
        .padding(.top, 6).frame(maxWidth: showing ? 1160 : 895, maxHeight: .infinity, alignment: .top)
        .sheet(item: Binding(get: {planner.largeChat ? nil:planner.draft},set:{if !planner.largeChat {planner.draft=$0}})) { job in
            ScheduleEditor(planner:planner,job:job)
        }
        .onChange(of: planner.showScheduled, initial: true) { _, show in
            guard show else { return }
            let requested = planner.selected
            showList(3)
            if let id = requested, planner.jobs.contains(where: { $0.id == id }) {
                selection = TodoSelection(id: id, focus: .result)
            }
            planner.selected = nil
            planner.showScheduled = false
        }
        .onChange(of: app.todoInspectionID, initial: true) { _, value in
            guard let id = value else { return }
            defer { app.todoInspectionID = nil }
            if open.contains(where: { $0.id == id }) { showList(0) }
            else if done.contains(where: { $0.id == id }) { showList(2) }
            else { app.flash(app.t("待办已移除", "This to-do has been removed.")); return }
            selection = TodoSelection(id: id, focus: .overview)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in day = Date() }
        .alert(
            app.t("删除这项待办？", "Delete this to-do?"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { request in
            Button(app.t("取消", "Cancel"), role: .cancel) {}
            Button(app.t("删除", "Delete"), role: .destructive) {
                guard !app.memoryReadOnly, live(request.item) != nil else { return }
                guard request.isCurrent(in: app.desk, records: memories.allRecords),
                      !app.storageProblem, !memories.error, memories.matchesSavedLibrary(),
                      AssistantEdits.matchesSavedDesk(app) else {
                    app.flash(app.t("待办或关联任务已变化，请重新查看。", "The to-do or a linked task changed. Review it again."))
                    return
                }
                app.discardTodo(request.item)
            }
        }
        .onChange(of: app.desk.todos.map(\.id)) { old, new in
            // Background additions shouldn't close a preview or override a
            // search/Dreaming jump delivered with the same desk update.
            guard selection == nil, app.todoInspectionID == nil, filter != 3 else { return }
            let previous = Set(old)
            if new.contains(where: { !previous.contains($0) }) { showList(0) }
        }
    }

    private func showList(_ index: Int) {
        selection = nil
        filter = index
        listRequest += 1
    }

    @ViewBuilder private func inspector(_ item: JournalTodo?, _ job: TodoSchedule?) -> some View {
        if let selection {
            TodoInspector(selection: selection, inspection: item.map(index.inspect), job: job,
                          scheduleMentions: job.map { index.mentions(in: $0.prompt) } ?? [],
                          change: { self.selection?.focus = $0 }, close: { self.selection = nil },
                          edit: {
                              if let item { edit(item) }
                              if let job, !job.running, planner.jobs.contains(job) { planner.draft = job }
                          }, chat: { if let item { chat(item) } })
                .id(selection.id)
                .transition(reduce ? .identity : .move(edge: .trailing).combined(with: .opacity))
        }
    }

    private func live(_ item: JournalTodo) -> JournalTodo? {
        let rows = TaskSync.visible(memories.records, app.desk, at: Date(), finished: item.finished != nil)
        guard rows.contains(item) else {
            app.flash(app.t("待办已变化，请重新查看。", "The to-do changed. Review it again."))
            return nil
        }
        // A grouped action aggregates proofs and ranking only for display.
        return item.privateTaskID == nil ? app.desk.todos.first(where: { $0.id == item.id }) : item
    }

    private func edit(_ item: JournalTodo) {
        guard !app.memoryReadOnly, let original = live(item) else { return }
        app.editTodo = original
    }

    private func chat(_ item: JournalTodo) {
        guard live(item) != nil else { return }
        let snapshot = TodoInspectionIndex(desk: app.desk, records: memories.allRecords).inspect(item)
        guard snapshot.allowsChat(app) else { return }
        app.sendToOddot(item)
    }

    private func header(_ completed: Int) -> some View {
        let date = day.formatted(Date.FormatStyle().month().day().weekday(.wide).locale(app.locale))
        return HStack(spacing: 14) {
            BriefingListArt().scaleEffect(0.67).frame(width: 64, height: 67)
            VStack(alignment: .leading, spacing: 5) {
                Text(app.t("奇异点待办", "Oddot tasks")).font(.system(size: 24, weight: .semibold))
                Text(date).font(.system(size: 13, weight: .medium)).foregroundStyle(Aizuri.secondary)
            }
            Spacer(minLength: 4)
            Button {
                showList(2)
            } label: {
                HStack(spacing: 8) {
                    metric(completed, app.t("今日完成", "Done today"), symbol: "checkmark.circle.fill", tint: Aizuri.jade)
                    Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(Aizuri.caption)
                }.padding(.vertical, 5).contentShape(Rectangle())
            }.buttonStyle(.plain)
                #if ODDOT_TODO_WINDOW_TEST
                .windowTarget("completed")
                #endif
                .help(app.t("查看全部已完成的待办", "View all completed tasks"))
        }.padding(.horizontal, 10).frame(height: 72)
    }

    private func metric(_ count: Int, _ label: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint).frame(width: 32, height: 32).background(app.visualStyle == .flow ? tint.opacity(0.105) : Aizuri.selected, in: .rect(cornerRadius: app.visualStyle == .flow ? 16 : 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(String(count)).font(.system(size: 20, weight: .semibold))
                    .monospacedDigit().contentTransition(reduce ? .identity : .numericText())
                Text(label).font(.caption).foregroundStyle(Aizuri.secondary)
            }
        }.padding(.horizontal, 3)
    }

    private func filters(open: Int, today: Int, done: Int) -> some View {
        HStack(spacing: 8) {
            Picker(app.t("筛选", "Filter"), selection: Binding(get: { filter }, set: showList)) {
                Text(app.t("未完成", "Open") + "  \(open)").tag(0)
                Text(app.t("今天与逾期", "Today & overdue") + "  \(today)").tag(1)
                Text(app.t("已完成", "Done") + "  \(done)").tag(2)
                Text(app.t("定时任务","Scheduled")+"  \(planner.jobs.count)").tag(3)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large).tourTarget(.scheduled)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            if filter != 3 && (filter == 2 ? done : filter == 1 ? today : open) > 0 {
                ViewThatFits(in: .horizontal) {
                    Text(filter == 2 ? app.t("最近完成", "Latest first") : app.t("按重要程度与进度排序", "Priority and progress"))
                        .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            Button { help.toggle() } label: {
                Image(systemName: "questionmark.circle").foregroundStyle(Aizuri.secondary)
            }.buttonStyle(.plain).accessibilityLabel(app.t("待办说明", "About to-dos"))
                .popover(isPresented: $help) { TodoGuideHelp() }
        }.padding(.horizontal, 5)
    }

    private func completionTransition(_ item: JournalTodo) -> AnyTransition {
        guard !reduce, item.finished == nil else { return .opacity }
        let label = item.proposedCompletion == nil ? app.t("已完成", "Completed") : app.t("已归档", "Archived")
        let flow = app.visualStyle == .flow
        return .asymmetric(insertion: .opacity, removal: .modifier(
            active: TodoDeparture(progress: 1, label: label, flow: flow),
            identity: TodoDeparture(progress: 0, label: label, flow: flow)))
    }

    private func todoRows(_ displayed: [JournalTodo]) -> some View {
        ForEach(displayed) { item in
            row(index.inspect(item)).id(item.id)
                .transition(completionTransition(item))
        }
    }

    private func rows(_ displayed: [JournalTodo]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                Group {
                    // Small lists need a real removal transition, including the
                    // last item. A lazy stack may retain an obsolete hit target.
                    if displayed.count <= 40 {
                        VStack(spacing: 6) { todoRows(displayed) }
                    } else {
                        LazyVStack(spacing: 6) { todoRows(displayed) }
                    }
                }.id(filter).padding(.vertical, 2).padding(.horizontal, 4)
            }
            .onChange(of: selection?.id, initial: true) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }.id(listRequest)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            BriefingInboxArt()
            Text(
                filter == 2
                    ? app.t("还没有完成记录", "No completed tasks")
                    : filter == 1
                        ? app.t("没有今天到期或逾期的待办", "Nothing due today or overdue")
                        : app.t("暂无待跟进的事项", "Nothing to follow up on")
            )
            .font(.system(size: 17, weight: .semibold))
            if filter == 0 {
                Text(
                    app.t(
                        "奇异点发现需要你跟进的事项后，会把待办和来源放在这里。",
                        "Tasks Oddot identifies will appear here with their sources.")
                )
                .font(.callout).foregroundStyle(Aizuri.secondary).multilineTextAlignment(.center)
            }
        }
    }

    private func row(_ info: TodoInspection) -> some View {
        let item = info.item
        let selected = selection?.id == item.id
        let important = item.priority && item.finished == nil
        let inspect: (TodoFocus) -> Void = { selection = TodoSelection(id: item.id, focus: $0) }
        let toggleHint = item.proposedCompletion == nil
            ? app.t("切换完成状态", "Toggle completion") : app.t("确认已完成", "Confirm completion")
        let expand = app.t("展开待办", "Inspect to-do")
        let attach = app.t("添加到主聊天草稿", "Add to main chat draft")
        return HStack(spacing: 8) {
            Button {
                guard !app.memoryReadOnly, var updated = live(item) else { return }
                if item.proposedCompletion != nil {
                    app.resolveCompletion(item, completed: true)
                    return
                }
                updated.finished = item.finished == nil ? Date() : nil
                if app.persist(updated) { app.syncTasks() }
            } label: {
                Image(systemName: item.finished == nil ? "square" : "checkmark.square.fill")
                    .font(.system(size: 19, weight: .regular)).frame(width: 44, height: 44).contentShape(Rectangle())
                    .foregroundStyle(item.finished == nil ? Aizuri.secondary : Aizuri.jade)
            }.buttonStyle(.plain).disabled(app.memoryReadOnly)
                #if ODDOT_TODO_WINDOW_TEST
                .windowTarget("toggle")
                #endif
                .help(toggleHint).accessibilityLabel(toggleHint + " · " + info.title)
            TodoSourceButton(inspection: info) { inspect(.sources) }
            TodoRowSummary(inspection: info, inspect: inspect)
            Button { chat(item) } label: {
                if app.visualStyle == .flow {
                    Image(systemName: "paperplane.fill").font(.system(size: 14)).foregroundStyle(.blue)
                        .frame(width: 29, height: 29).background(.blue.opacity(0.10), in: Circle())
                } else { DispatchPlane() }
            }.buttonStyle(.plain)
                #if ODDOT_TODO_WINDOW_TEST
                .windowTarget("todoChatPlane")
                #endif
                .disabled(!info.allowsChat(app))
                .accessibilityIdentifier("todo.chat.attach." + item.id.uuidString)
                .accessibilityLabel(attach).help(info.chatHint(app))
            Menu {
                Button(app.t("编辑", "Edit"), systemImage: "pencil") { edit(item) }.disabled(app.memoryReadOnly)
                Button(app.t("预览 Work 草稿", "Preview Work draft"), systemImage: "doc.text") { inspect(.work) }
                Button(app.t("在任务中查看", "Open in Tasks"), systemImage: "square.stack.3d.up") {
                    guard live(item) != nil else { return }
                    app.syncTasks()
                    let id = item.privateTaskID ?? app.desk.taskPairs?.first {
                        $0.todo == item.id && $0.muted != true
                    }?.task ?? item.id
                    app.taskDestination = TaskDestination(task: id, sample: false)
                    app.navigate(.topic(.tasks))
                }
                if item.privateTaskID == nil && !app.memoryReadOnly {
                    Divider()
                    Button(app.t("删除", "Delete"), systemImage: "trash", role: .destructive) {
                        guard live(item) != nil else { return }
                        deleting = TodoRemoval(item, desk: app.desk, records: memories.allRecords)
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.title3).frame(width: 22, height: 28)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(app.t("更多待办操作", "More to-do actions"))
            Button {
                if selected { selection = nil } else { inspect(.overview) }
            } label: {
                Image(systemName: selected ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold)).frame(width: 21, height: 32)
                    .foregroundStyle(selected ? Aizuri.accent : Aizuri.caption).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel((selected ? app.t("收起待办", "Collapse to-do") : expand) + " · " + info.title)
                .help(selected ? app.t("收起待办", "Collapse to-do") : expand)
        }.padding(.leading, 2).padding(.trailing, 6).padding(.vertical, 5)
            .background {
                // Keep the corner in the row's existing tap target, behind all controls.
                Color.clear.overlay(alignment: .topLeading) {
                    if important || info.locked {
                        TodoCornerMark(important: important, localOnly: info.locked)
                            .padding(.top, app.visualStyle == .flow ? 4 : 0)
                            .padding(.leading, app.visualStyle == .flow ? 7 : 0)
                    }
                }.clipShape(RoundedRectangle(cornerRadius: app.visualStyle == .flow ? 12 : 8, style: .continuous))
                    .contentShape(Rectangle()).onTapGesture { inspect(.overview) }
            }
            .background {
                if app.visualStyle == .flow {
                    Color.clear.modifier(MemoryPanel(radius: 12, selected: selected, color: app.accent))
                } else {
                    Color.clear.printSurface(selected ? Aizuri.selected : important ? Aizuri.well : Aizuri.field,
                                             radius: 8, focused: selected)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Each status has a distinct shape in either appearance, even without color.
private struct TodoCornerMark: View {
    @EnvironmentObject private var app: OddotStore
    @Environment(\.oddotStyle) private var style
    let important: Bool
    let localOnly: Bool

    private var label: String {
        if important && localOnly { return app.t("重要 · 不可转交 Work", "Important · Unavailable to Work") }
        return important ? app.t("重要", "Important") : app.t("不可转交 Work", "Unavailable to Work")
    }

    private func band(_ start: CGFloat, _ end: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: start, y: 0))
            path.addLine(to: CGPoint(x: end, y: 0))
            path.addLine(to: CGPoint(x: 0, y: end))
            path.addLine(to: CGPoint(x: 0, y: start))
            path.closeSubpath()
        }
    }

    private var printedBands: some View {
        let side: CGFloat = important && localOnly ? 28 : 21
        return ZStack {
            if important {
                band(8, localOnly ? 16 : 21)
                    .fill(style.palette.danger.adaptive)
            }
            if localOnly {
                let start: CGFloat = important ? 18 : 11
                let blue = style.palette.lake.adaptive
                band(start, start + 4).fill(blue)
                band(start + 6, start + 10).fill(blue)
            }
        }
        .frame(width: side, height: side)
    }

    // These stay above the checkbox even on a single-line row. Don't expand the row's hit area.
    private func symbol(_ name: String, from start: Color, to end: Color) -> some View {
        Image(systemName: name)
            .resizable().scaledToFit().frame(width: 10, height: 10)
            .foregroundStyle(LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(color: start.opacity(0.24), radius: 2)
    }

    var body: some View {
        Group {
            if style == .flow {
                let palette = style.palette
                HStack(spacing: 3) {
                    if important {
                        symbol("flag.fill", from: palette.danger.adaptive, to: palette.seal.adaptive)
                    }
                    if localOnly {
                        symbol("lock.fill", from: palette.lake.adaptive, to: palette.slate.adaptive)
                    }
                }.fixedSize()
            } else {
                printedBands
            }
        }
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct TodoRowSummary: View {
    @EnvironmentObject private var app: OddotStore
    let inspection: TodoInspection
    let inspect: (TodoFocus) -> Void
    private var item: JournalTodo { inspection.item }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let reference = app.todoReference(item) {
                    TodoReferenceButton(reference: reference)
                        #if ODDOT_TODO_WINDOW_TEST
                        .windowTarget("todoRowReference", value: reference)
                        #endif
                }
                TodoLinkedTitle(title: inspection.title, connections: inspection.titleLinks, inspect: inspect)
                    .font(.system(size: 14, weight: item.priority ? .semibold : .medium))
                    .foregroundStyle(item.finished == nil ? Aizuri.ink : Aizuri.caption)
                    .strikethrough(item.finished != nil).lineLimit(3)
                    #if ODDOT_TODO_WINDOW_TEST
                    .windowTarget("inspect")
                    #endif
            }
            if item.due != nil || !inspection.connections.isEmpty || item.proposedCompletion != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        if let due = item.due {
                            let date = due.formatted(Date.FormatStyle().month().day().hour().minute().locale(app.locale))
                            let late = due < Date() && item.finished == nil
                            chip(date, icon: late ? "exclamationmark.circle" : "calendar",
                                 color: late ? Aizuri.danger : Aizuri.lake, focus: .timing)
                                .accessibilityLabel((late ? app.t("已逾期", "Overdue") : app.t("截止时间", "Due")) + " · " + date)
                        }
                        if item.proposedCompletion != nil {
                            chip(app.t("待确认", "Review"), icon: "checkmark.seal", color: Aizuri.warning, focus: .overview)
                        }
                        ForEach(inspection.badges) { link in
                            chip(link.title, icon: link.symbol, color: link.record?.category.color ?? Aizuri.jade, focus: link.id)
                                .accessibilityLabel(link.kind(app.english) + " · " + link.title)
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ text: String, icon: String, color: Color, focus: TodoFocus) -> some View {
        Button { inspect(focus) } label: {
            Label(text, systemImage: icon).lineLimit(1).font(.caption.weight(.medium)).foregroundStyle(color)
                .frame(maxWidth: 165).padding(.horizontal, 7).frame(height: 23)
                .background(color.opacity(0.10), in: .rect(cornerRadius: 5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(text)
    }
}

/// Attach each highlight to its actual text runs, including wrapped runs. The
/// ordinary title and the highlights are separate keyboard actions. No URLs or
/// guesses about glyph widths are needed to route a click.
struct TodoLinkedTitle: View {
    @EnvironmentObject private var app: OddotStore
    let title: String
    var connections: [TodoConnection] = []
    let inspect: (TodoFocus) -> Void

    private struct Target: TextAttribute { let index: Int }
    private struct Hit {
        let index: Int
        let rect: CGRect
        let first: Bool
    }

    var body: some View {
        let marks = TodoMark.matches(title, connections: connections)
        let label = Button { inspect(.overview) } label: {
            markup(marks).multilineTextAlignment(.leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
        if marks.isEmpty {
            label
        } else {
            label.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    let hits = targets(in: layouts, proxy: proxy)
                    ForEach(hits.indices, id: \.self) { i in
                        let hit = hits[i]
                        if marks.indices.contains(hit.index) {
                            let mark = marks[hit.index]
                            Button { inspect(mark.focus) } label: {
                                Color.clear.frame(width: hit.rect.width, height: hit.rect.height)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .focusable(hit.first).accessibilityHidden(!hit.first)
                                .accessibilityLabel(String(title[mark.range]))
                                .position(x: hit.rect.midX, y: hit.rect.midY)
                        }
                    }
                }
            }
        }
    }

    private func targets(in layouts: Text.LayoutKey.Value, proxy: GeometryProxy) -> [Hit] {
        var result: [Hit] = []
        var seen = Set<Int>()
        for layout in layouts {
            let origin = proxy[layout.origin]
            for line in layout.layout {
                for run in line {
                    guard let target = run[Target.self] else { continue }
                    let rect = run.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y)
                    result.append(Hit(index: target.index, rect: rect, first: seen.insert(target.index).inserted))
                }
            }
        }
        return result
    }

    private func markup(_ marks: [TodoMark]) -> Text {
        guard !marks.isEmpty else { return Text(verbatim: title.isEmpty ? app.t("未命名", "Untitled") : title) }
        var result = Text(verbatim: "")
        var cursor = title.startIndex
        for (index, mark) in marks.prefix(64).enumerated() {
            let before = Text(verbatim: String(title[cursor..<mark.range.lowerBound]))
            var span = AttributedString(title[mark.range])
            let color = mark.focus == .timing ? Aizuri.lake : Aizuri.jade
            span.foregroundColor = color
            span.backgroundColor = color.opacity(0.12)
            span.underlineStyle = .single
            let link = Text(span).customAttribute(Target(index: index))
            result = Text("\(result)\(before)\(link)")
            cursor = mark.range.upperBound
        }
        return Text("\(result)\(Text(verbatim: String(title[cursor...])))")
    }
}

/// The negative diagonal is the fold of the sheet. A short translation moves
/// just the paper on hover, keeping the button and its hit region stationary.
private struct DispatchPlane: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover = false

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            context.scaleBy(x: scale, y: scale)
            var sheet = Path()
            sheet.move(to: CGPoint(x: 1, y: 10))
            sheet.addLine(to: CGPoint(x: 23, y: 1))
            sheet.addLine(to: CGPoint(x: 15, y: 23))
            sheet.addLine(to: CGPoint(x: 10, y: 14))
            sheet.addLine(to: CGPoint(x: 19, y: 5))
            sheet.addLine(to: CGPoint(x: 8, y: 12.8))
            sheet.closeSubpath()
            context.fill(sheet, with: .color(Aizuri.daylight))
            var fold = Path()
            fold.addLines([CGPoint(x: 9, y: 15), CGPoint(x: 11.2, y: 18.4), CGPoint(x: 8, y: 21)])
            fold.closeSubpath()
            context.fill(fold, with: .color(Aizuri.pale))
        }
        .frame(width: 18, height: 18)
        .offset(x: enabled && hover && !reduced ? 1.4 : 0, y: enabled && hover && !reduced ? -1.4 : 0)
        .frame(width: 31, height: 31)
        .background(enabled ? Aizuri.seal : Aizuri.azurite, in: .rect(cornerRadius: 7))
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Aizuri.ink, lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: hover)
    }
}

// The sheet can outlive a Dreaming pass or a sync. Keep its opening state
// separate from the draft and apply only edits to the four visible fields.
struct TodoEditSession {
    enum Failure: Error { case changed, storage }
    let original: JournalTodo
    let creating: Bool
    private let owner: UUID?

    init(_ original: JournalTodo, desk: PersonalDesk) {
        self.original = original
        owner = desk.taskPairs?.first { $0.todo == original.id }?.task
        creating = original.privateTaskID == nil && owner == nil &&
            !desk.todos.contains { $0.id == original.id } &&
            desk.todoNumbers?.isReserved(original.id) != true
    }

    @MainActor func save(_ draft: JournalTodo, in app: OddotStore) throws {
        guard !app.memoryReadOnly, !app.storageProblem, let library = app.assistantLibrary,
              !library.error, !library.dreamWriting, !DreamTransaction.hasPending(home: app.home),
              library.matchesSavedLibrary(), AssistantEdits.matchesSavedDesk(app) else { throw Failure.storage }
        let id = original.id
        let title = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft.id == id, draft.privateTaskID == original.privateTaskID,
              !title.isEmpty, title.count <= 1600 else { throw Failure.changed }
        let desk = app.desk
        var latest: JournalTodo
        if creating {
            // An ID reserved for a deleted reminder is never a new reminder.
            guard !desk.todos.contains(where: { $0.id == id }), desk.todoNumbers?.isReserved(id) != true,
                  !library.allRecords.contains(where: { $0.id == id || $0.privateReminder?.id == id }),
                  desk.taskPairs?.contains(where: { $0.todo == id || $0.task == id }) != true
            else { throw Failure.changed }
            latest = original
        } else if let task = original.privateTaskID {
            // Project the current private task, including its own reminder metadata.
            // It must never fall through into the shareable desk after deletion.
            guard id == task, let row = library.records.first(where: { $0.id == task && $0.isPrivate && $0.category == .tasks }),
                  let current = TaskSync.visible([row], desk, at: Date(), finished: row.state >= 4)
                    .first(where: { $0.privateTaskID == task }) else { throw Failure.changed }
            latest = current
        } else {
            // Use the actual reminder, not an action group's display-only fields.
            guard let current = desk.chatTodos(in: library.allRecords).first(where: { $0.id == id }),
                  current.created == original.created else { throw Failure.changed }
            let pair = desk.taskPairs?.first { $0.todo == id }
            guard owner == nil || owner == pair?.task else { throw Failure.changed }
            latest = current
            // A paired task may already have changed before the queued sync
            // publishes its fields to the desk. Do not overwrite such an edit.
            if let pair, let task = library.records.first(where: { $0.id == pair.task }) {
                if title != original.text && TodoDiscovery.hash(task.title) != pair.titleHash && title != task.title ||
                    draft.due != original.due && task.taskDeadline != pair.due && draft.due != task.taskDeadline ||
                    draft.priority != original.priority && (task.importance == 2) != pair.important && draft.priority != (task.importance == 2) ||
                    draft.taskDomain != original.taskDomain && task.taskDomain != pair.domain && draft.taskDomain != task.taskDomain {
                    throw Failure.changed
                }
            }
        }
        let before = latest
        func apply<T: Equatable>(_ key: WritableKeyPath<JournalTodo, T>, _ value: T) throws {
            let prior = original[keyPath: key]
            guard creating || value != prior else { return }
            guard latest[keyPath: key] == prior || latest[keyPath: key] == value else { throw Failure.changed }
            latest[keyPath: key] = value
        }
        try apply(\.text, title)
        try apply(\.priority, draft.priority)
        try apply(\.due, draft.due)
        try apply(\.taskDomain, draft.taskDomain)
        guard creating || latest != before else { return }
        guard app.persist(latest) else { throw Failure.storage }
    }
}

struct TodoEditor: View {
    @EnvironmentObject var app: OddotStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var writing: Bool
    @State private var session: TodoEditSession?
    @State private var failure: TodoEditSession.Failure?
    @State private var fallbackDate: Date?
    @State var item: JournalTodo
    private var title: String { item.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { !title.isEmpty && title.count <= 1600 }
    private var tint: Color { item.taskDomain == TopicArea.life.rawValue ? Aizuri.jade : app.accent }
    private func save() {
        guard !app.memoryReadOnly, valid, let session else { return }
        do { try session.save(item, in: app) }
        catch let reason as TodoEditSession.Failure { failure = reason; return }
        catch { failure = .storage; return }
        app.flash(app.t("已保存到待办", "Saved to to-dos"))
        dismiss()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                SheetHeading(session?.creating == false || item.privateTaskID != nil || app.desk.todos.contains(where: { $0.id == item.id })
                             ? app.t("编辑待办", "Edit to-do") : app.t("新建待办", "New to-do"),
                             "checkmark.circle.fill", tone: tint)
                Spacer()
                if item.privateTaskID != nil {
                    Label(app.t("私密", "Private"), systemImage: "lock.fill").foregroundStyle(Aizuri.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField(app.t("需要做什么？", "What needs doing?"), text: $item.text, axis: .vertical)
                        .textFieldStyle(.plain).lineLimit(3...6)
                        .font(.system(size: 16, weight: .medium)).focused($writing)
                        .sheetInset().accessibilityLabel(app.t("待办内容", "To-do"))
                        .chatReturn { save() }
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            Label(app.t("任务类型", "Area"), systemImage: "square.grid.2x2")
                            Spacer()
                            Picker(app.t("任务类型", "Area"), selection: $item.taskDomain) {
                                ForEach(TopicArea.allCases, id: \.self) { area in
                                    Text(area.label(app.english)).tag(area.stored)
                                }
                            }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        }
                        Divider()
                        Toggle(isOn: $item.priority) {
                            HStack {
                                Label(app.t("标为重要", "Mark as important"), systemImage: item.priority ? "flag.fill" : "flag")
                                    .foregroundStyle(item.priority ? Aizuri.accent : Aizuri.ink)
                                Spacer()
                            }
                        }
                        Divider()
                        Toggle(isOn: Binding(
                            get: { item.due != nil },
                            set: { on in
                                if let due = item.due { fallbackDate = due }
                                item.due = on ? fallbackDate ?? Date().addingTimeInterval(3600) : nil
                            }
                        )) {
                            HStack {
                                Label(app.t("设置截止时间", "Set due date"), systemImage: "calendar")
                                Spacer()
                            }
                        }
                        if item.due != nil {
                            DatePicker(app.t("截止时间", "Due"),
                                       selection: Binding(get: { item.due ?? Date() }, set: { item.due = $0 }))
                                .datePickerStyle(.field).frame(maxWidth: .infinity, alignment: .trailing)
                                .transition(reduced ? .identity : .opacity.combined(with: .move(edge: .top)))
                        }
                    }.toggleStyle(.switch).sheetInset()
                }.padding(2).disabled(app.memoryReadOnly)
            }.scrollBounceBehavior(.basedOnSize)
            .animation(reduced ? nil : .smooth(duration: 0.2), value: item.due != nil)
            HStack(spacing: 10) {
                if app.memoryReadOnly {
                    SheetNote(app.dreamReadOnlyHint)
                } else if failure == .changed {
                    SheetNote(app.t("待办已变更或移除。请复制草稿后重新打开。", "To-do changed or removed. Copy your draft and reopen."), warning: true)
                } else if failure == .storage {
                    SheetNote(app.t("暂时无法保存，请保留草稿后重试。", "Couldn’t save. Keep your draft and retry."), warning: true)
                } else if title.count > 1600 {
                    SheetNote(app.t("请精简至 1,600 字以内。", "Limit the text to 1,600 characters."), warning: true)
                }
                Spacer(minLength: 0)
                Button(app.t("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(app.t("保存", "Save")) { save() }
                    #if ODDOT_TODO_WINDOW_TEST
                    .windowTarget("save")
                    #endif
                    .keyboardShortcut(.defaultAction).buttonStyle(SheetPrimary()).disabled(app.memoryReadOnly || !valid)
            }.sheetControls()
        }
        .padding(22).sheetBounds(width: 488, height: 424).sheetTint(tint)
        .onAppear {
            if session == nil { session = TodoEditSession(item, desk: app.desk) }
            writing = true
        }
    }
}

private struct TodoGuideHelp: View {
    @EnvironmentObject private var app: OddotStore
    @Environment(\.oddotStyle) private var style
    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            Text(app.t("待办是怎样更新的？","How do to-dos change?")).font(.headline)
            Label {
                Text(style == .flow
                     ? app.t("小旗表示重要，完成后隐藏。", "A flag marks an important to-do until it’s done.")
                     : app.t("实心斜角标表示重要，完成后隐藏。", "A solid corner band marks an important to-do until it’s done."))
            } icon: {
                TodoCornerMark(important: true, localOnly: false).accessibilityHidden(true)
            }
            Label {
                Text(style == .flow
                     ? app.t("小锁表示不可转交 Work。主聊天开启完全访问后，可直接查询私密待办（如 #P1）。",
                             "A lock means no Work handoff. With Full access, ask about private tasks like #P1 in the main chat.")
                     : app.t("青蓝双线表示不可转交 Work。主聊天开启完全访问后，可直接查询私密待办（如 #P1）。",
                             "Twin blue lines mean no Work handoff. With Full access, ask about private tasks like #P1 in the main chat."))
            } icon: {
                TodoCornerMark(important: false, localOnly: true).accessibilityHidden(true)
            }
            Label(app.t("点普通编号复制引用，在聊天里问“待办 #12 什么时候到期？”排序或完成后编号不变。",
                        "Click a regular number to copy it, then ask “When is to-do #12 due?” Numbers stay the same after sorting or completion."),
                  systemImage: "number")
            Label(app.t("点击待办或高亮项，在右侧核对任务、时间和关联。","Select a row or a highlight to inspect the task, dates and links."),systemImage:"sidebar.right")
            Label(app.t("点纸飞机将待办附加到主聊天草稿，确认后再发送。要预览 Work 草稿，请点「更多操作」。",
                        "The paper plane attaches the to-do to your main chat draft. Review it before sending. Use More to preview a Work draft."), systemImage: "paperplane")
            Label(app.t("点击奇异点图标可查看来源和隐私状态，角标表示更多依据。","Select the Oddot icon to check sources and privacy. The badge counts additional references."),systemImage:"doc.text.magnifyingglass")
            Label(app.t("点「自动归档」查看奇异点建议完成的工作，确认后会同步更新任务和待办。","Open Auto-archive to review suggestions. Confirmation updates linked tasks and to-dos."),systemImage:"checkmark.seal")
            Label(app.t("可逐条确认或点「全部确认完成」。还在做的事请选「仍需跟进」。","Confirm individually or choose Confirm all. Use Keep open for work in progress."),systemImage:"info.circle")
        }.font(.callout).fixedSize(horizontal:false,vertical:true).padding(18).frame(width:350,alignment:.leading)
    }
}
