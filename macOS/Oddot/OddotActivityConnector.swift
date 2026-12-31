import SwiftUI

/// A small index of actions. The original record supplies its display name at read time.
/// No prompts, replies, previous values, file paths or bodies are copied into the index.
struct OddotChange: Codable, Identifiable {
    var id = UUID()
    var at = Date()
    let target: UUID
    let area: String
    let action: String
    var details: [String] = []
    var viaAssistant = false
    // Only canonical prompt indexes, never caller-provided keys or values.
    var fieldIDs: [Int]? = nil

    var evidenceRef: String { DreamInputs.reference("oddot", "change/" + id.uuidString) }
    var isProjectEdit: Bool { area == "memory" && action == "修改项目" }
    var namesProject: Bool { area == "memory" && (action == "修改项目" || action == "新增项目") }

    static func memoryChanges(_ old: [MemoryRecord], _ new: [MemoryRecord], assistant: Bool) -> [Self] {
        // The shared desk must not identify protected records, even when
        // removed, restored or switched between private and public.
        func protected(_ row: MemoryRecord) -> Bool { row.isPrivate || row.isFrozen }
        let prior = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let current = Set(new.map(\.id))
        var changes = [Self]()
        for row in new {
            let previous = prior[row.id]
            guard previous != row, !protected(row), previous.map(protected) != true else { continue }
            var fields = [String]()
            var fieldIDs = [Int]()
            if let before = previous {
                if row.title != before.title { fields.append("标题") }
                if row.body != before.body { fields.append("正文") }
                if row.fields != before.fields {
                    let prompts = row.category.prompts
                    if row.category == before.category {
                        fieldIDs = prompts.indices.filter {
                            row.fields[String($0), default: ""] != before.fields[String($0), default: ""]
                        }
                        fields += fieldIDs.map { prompts[$0].0 }
                    }
                    let keys = Set(row.fields.keys).union(before.fields.keys)
                    let known = row.category == before.category ? Set(prompts.indices.map(String.init)) : []
                    if keys.subtracting(known).contains(where: { row.fields[$0] != before.fields[$0] }) {
                        fields.append("其他字段")
                    }
                }
                if row.state != before.state { fields.append("状态") }
                if row.taskDeadline != before.taskDeadline { fields.append("截止时间") }
                if row.importance != before.importance { fields.append("重要程度") }
                if row.links != before.links { fields.append("关联") }
                if row.pinned != before.pinned { fields.append(row.pinned ? "固定" : "取消固定") }
                if row.category != before.category || row.taskDomain != before.taskDomain
                    || row.peopleGroup != before.peopleGroup
                {
                    fields.append("分类")
                }
                if row.isPrivate != before.isPrivate { fields.append("可见范围") }
                if row.photo != before.photo { fields.append("头像") }
                if row.source != before.source || row.occurred != before.occurred { fields.append("来源或时间") }
                if fields.isEmpty { continue }
            }
            changes.append(
                Self(
                    target: row.id, area: "memory",
                    action: (previous == nil ? "新增" : "修改") + row.category.name(false), details: fields,
                    viaAssistant: assistant, fieldIDs: fieldIDs.isEmpty ? nil : fieldIDs))
        }
        for row in old where !current.contains(row.id) && !protected(row) {
            changes.append(
                Self(target: row.id, area: "memory", action: "移除" + row.category.name(false), viaAssistant: assistant)
            )
        }
        return changes
    }
}

extension PersonalDesk {
    mutating func record(_ changes: [OddotChange]) {
        guard !changes.isEmpty else { return }
        activity = Array(((activity ?? []) + changes).suffix(6000))
    }
    mutating func trackTodo(_ item: JournalTodo, assistant: Bool) {
        var fields = [String]()
        let old = todos.first { $0.id == item.id }
        if let old {
            if old.text != item.text { fields.append("标题") }
            if old.due != item.due { fields.append("截止时间") }
            if old.priority != item.priority { fields.append("重要程度") }
            if old.taskDomain != item.taskDomain { fields.append("分类") }
            if old.finished != nil && item.finished == nil { fields.append("重新打开") }
            // Completions already have their own timestamp in the to-do source.
            if fields.isEmpty { return }
        } else if !assistant {
            return
        }
        record([
            OddotChange(
                target: item.id, area: "todo", action: old == nil ? "新增待办" : "修改待办", details: fields,
                viaAssistant: assistant)
        ])
    }
}

enum OddotActivityConnector {
    static let source = "oddot"
    static func matches(_ query: String) -> Bool {
        "奇异点 Oddot 自身活动 对话 消息 个人记忆 待办 变更 操作 self activity chat memory edits changes tasks".localizedStandardContains(
            query)
    }
    static func read(root: URL, start: Date, end: Date) throws -> [DreamEvidence] {
        let local = try DreamInputs.read(root: root, sources: [], start: start, end: end)
        guard !local.unavailable.contains(source) else { throw MemoryTools.Issue.unavailable }
        return local.rows.filter { [source, "todos", "notes"].contains($0.source) }
    }
}

struct OddotActivityCard: View {
    @EnvironmentObject private var app: OddotStore
    @State private var open = false
    private func t(_ cn: String, _ en: String) -> String { app.t(cn, en) }
    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 13) {
                Prism().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 5) {
                    Text(t("奇异点自身活动", "Oddot activity")).font(.headline)
                    Text(t("本机对话、记忆和待办变更，随整理自动读取。", "Reads local chats, memory and to-do changes during each pass."))
                        .font(.callout).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 5)
                Text(t("最近活动", "Recent activity")).font(.callout)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Aizuri.secondary)
            }.padding(15).printSurface(Aizuri.well).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("connector.activity")
            .sheet(isPresented: $open) { OddotActivityHistory() }
    }
}

struct OddotActivityHistory: View {
    @EnvironmentObject private var app: OddotStore
    @EnvironmentObject private var store: MemoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var events: [DreamEvidence]?
    @State private var projectEvents = [String: OddotChange]()
    @State private var problem = false
    @State private var query = ""
    private func t(_ cn: String, _ en: String) -> String { app.t(cn, en) }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Prism().frame(width: 29, height: 29)
                Text(t("奇异点 · 最近 7 天", "Oddot · Last 7 days")).font(.title2.bold())
                Spacer()
                Button(t("完成", "Done")) { dismiss() }.keyboardShortcut(.defaultAction).onExitCommand { dismiss() }
            }
            Text(
                t(
                    "仅在本机读取已保存的记录。回复只作对话背景，修改记录从启用此版本起保留。",
                    "Reads saved records locally. Replies provide context only. Change history starts with this version."
                )
            )
            .foregroundStyle(Aizuri.secondary).font(.callout)
            TextField(t("搜索对话与修改", "Search chats and changes"), text: $query).insetField()
            if let events {
                let revisions = store.visibleProjectHistory
                let visible = Set(store.records.lazy.filter(\.canShowProjectHistory).map(\.id))
                let shown = events.filter { event in
                    // The sheet may still be open when a live edit revokes access.
                    if let edit = projectEvents[event.ref],
                       !visible.contains(edit.target) || !store.currentProjectEvent(edit) { return false }
                    return query.isEmpty || event.displayTitle(app.english).localizedStandardContains(query)
                        || event.displayDetail(app.english).localizedStandardContains(query)
                }
                if shown.isEmpty {
                    ContentUnavailableView(
                        query.isEmpty ? t("最近 7 天暂无活动", "No activity in the last 7 days") : t("暂无匹配活动", "No matching activity"),
                        systemImage: query.isEmpty ? "clock" : "magnifyingglass"
                    )
                    .frame(maxWidth:.infinity, maxHeight:.infinity, alignment:.center)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 13) {
                            ForEach(shown, id: \.ref) { event in
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: event.mine == true ? "person.crop.circle" : "sparkles")
                                        .foregroundStyle(Aizuri.accent).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(verbatim: event.displayTitle(app.english)).font(.headline).lineLimit(1)
                                            Spacer()
                                            Text(event.date, format: .dateTime.month().day().hour().minute()).font(
                                                .caption
                                            ).foregroundStyle(Aizuri.secondary)
                                        }
                                        Text(verbatim: event.displayDetail(app.english)).lineLimit(4).textSelection(.enabled)
                                        if let edit = projectEvents[event.ref], edit.isProjectEdit {
                                            if let revision = revisions[edit.target]?.first(where: { $0.id == edit.id }) {
                                                ProjectRevisionDisclosure(revision: revision)
                                            } else {
                                                Text(t("未保留历史值", "Historical values unavailable"))
                                                    .font(.caption).foregroundStyle(Aizuri.secondary)
                                            }
                                        }
                                    }
                                }
                                Divider()
                            }
                        }.padding(.trailing, 8)
                    }
                }
            } else if problem {
                ContentUnavailableView(t("记录暂时无法读取", "Activity unavailable"), systemImage: "exclamationmark.triangle")
                    .frame(maxWidth:.infinity, maxHeight:.infinity, alignment:.center)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(22).sheetBounds(width: 650, height: 515).sheetTint(app.accent)
            .task {
                let root = app.home.deletingLastPathComponent()
                let end = Date()
                let start = Calendar.current.date(byAdding: .day, value: -7, to: end)!
                let recent = (app.desk.activity ?? []).filter {
                    $0.namesProject && $0.at >= start && $0.at < end
                }
                projectEvents = Dictionary(recent.map { ($0.evidenceRef, $0) }, uniquingKeysWith: { first, _ in first })
                do {
                    events = try await Task.detached(priority: .utility) {
                        try OddotActivityConnector.read(root: root, start: start, end: end).sorted {
                            $0.date > $1.date
                        }
                    }.value
                } catch { problem = true }
            }
    }
}

/// Both entry points resolve differences by the exact committed event UUID.
/// Old actions and expired entries must never be reconstructed from today's card.
struct ProjectRevisionDisclosure: View {
    @EnvironmentObject private var app: OddotStore
    @EnvironmentObject private var store: MemoryStore
    let revision: ProjectRevision
    var detail = false
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded, let live = store.projectHistory(for: revision.target).first(where: { $0.id == revision.id }) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(live.differences) { field in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: field.label(app.english)).font(.callout.weight(.semibold))
                            value(app.t("修改前", "Before"), field.display(field.before, app.english))
                            value(app.t("修改后", "After"), field.display(field.after, app.english))
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10).printSurface(Aizuri.well)
            }
        } label: {
            if detail {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(revision.viaAssistant ? app.t("奇异点", "Oddot") : app.t("我", "You"))
                        Text(revision.at, format: .dateTime.year().month().day().hour().minute().second())
                    }.font(.caption).foregroundStyle(Aizuri.secondary)
                    Text(verbatim: revision.differences.map { $0.label(app.english) }.joined(separator: " · "))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(app.t("对比修改前后", "Compare before and after")).font(.callout).foregroundStyle(Aizuri.accent)
            }
        }.accessibilityIdentifier("project.revision." + revision.id.uuidString)
    }

    private func value(_ caption: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption).font(.caption).foregroundStyle(Aizuri.secondary)
            if text.isEmpty {
                Text(app.t("空白", "Empty")).italic().foregroundStyle(Aizuri.secondary)
            } else {
                Text(verbatim: text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
