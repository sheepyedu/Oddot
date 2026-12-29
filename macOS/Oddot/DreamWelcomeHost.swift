import SwiftUI

extension OddotStore {
    // Consent can expire after the first pass. The Dream tab handles that
    // separately without restoring first-run controls on the main window.
    var showsFirstDreamShortcut: Bool { firstDream != nil && !didCompleteFirstDream }

    var showsChatLanding: Bool { section == .oddot && mode == .chat && !hasConversationContent }
}

/// Keep the landing artwork attached to the window, even when one or more notices appear.
/// A populated transcript instead reserves a row so notices never obscure a message.
struct DreamHomeGate: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var hub = ConnectorHub.shared

    private var showWelcome: Bool { app.needsFirstDream && !app.firstRunning && app.mode == .chat }
    private var welcome: some View {
        HStack {
            let all = hub.items.filter(\.dreamEnabled)
            let ready = all.filter { !$0.issue && $0.lastSync != nil }.count
            Text(app.t("首次 Dream · 已就绪 \(ready) / \(all.count) 个来源","First Dream · \(ready) of \(all.count) sources ready"))
                .font(.callout.weight(.medium))
            Button(app.t("检查权限","Permissions")) { app.firstPanel = .permissions }
            Button(app.t("核对来源","Check sources")) { app.returnToFirstDream() }
        }.buttonStyle(.borderless).padding(.horizontal,14).padding(.vertical,6)
            .printSurface(Aizuri.field, radius: 7)
    }
    var body: some View {
        VStack(spacing: 6) {
            if showWelcome && !app.showsChatLanding { welcome }
            DeskHome()
        }
        .overlay(alignment: .top) {
            if app.showsChatLanding {
                VStack(spacing: 6) {
                    if app.memoryReadOnly { DreamReadOnlyBar() }
                    if showWelcome { welcome }
                }
            }
        }
    }
}

struct DreamFirstProgress: View {
    @EnvironmentObject private var app: OddotStore
    @EnvironmentObject private var library: MemoryStore
    @ObservedObject private var runtime = DreamRuntime.shared
    @ObservedObject private var hub = ConnectorHub.shared
    @State private var info: DreamingEngine.FirstProgress?
    @State private var hideWaiting = false

    var body: some View {
        if app.showsFirstDreamShortcut, let setup = app.firstDream, let days = setup.days, runtime.history.cursor == nil {
            VStack(alignment: .leading, spacing: 12) {
                if !hideWaiting && (!app.homeProviderReady || app.homeAccess != .full) {
                    DreamWelcomeCard(
                        connected: hub.items.filter { $0.dreamEnabled }.count, waiting: true,
                        onConnect: { app.navigate(.page(.connectors)) }, onStart: { _ in },
                        onLater: {
                            hideWaiting = true
                            app.mode = .chat
                        }
                    )
                    .frame(maxWidth: .infinity)
                }
                HStack {
                    Label(info?.discovery != nil || app.firstDream?.runID != nil
                        ? app.t("首次整理 · 全部历史", "First pass · All history")
                        : app.t("首次整理 · \(days) 天", "First pass · \(days) days"), systemImage: "moon.stars.fill")
                        .font(.headline).foregroundStyle(Aizuri.accent)
                    Spacer()
                    if !app.homeProviderReady {
                        Button(app.t("设置模型服务", "Set up model provider")) { app.openHomeProviderSetup() }
                    } else if app.homeAccess != .full {
                        Button(app.t("返回首页设置权限", "Change access on Home")) { app.mode = .chat }
                    } else if runtime.paused {
                        Text(app.t("已暂停", "Paused"))
                    } else if runtime.running == nil {
                        Button(app.t("继续整理", "Resume")) { runtime.tick(app: app, memories: library, manual: true) }
                            .disabled(hub.refreshing || app.pending != nil)
                    }
                }
                if let progress=info?.discovery {
                    HStack {
                        if !runtime.paused {ProgressView().controlSize(.small)}
                        Text(progress.detail(app.english)).fontWeight(.medium)
                    }
                    Text(FirstDreamHelp.estimate(app.english)).font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
                    if progress.indexed>0 {
                        Text(progress.counts(app.english)).monospacedDigit().foregroundStyle(Aizuri.secondary)
                    }
                } else if let info, info.total > 0 {
                    if let plan=info.distribution,let phase=info.detail(app.english) {
                        HStack {
                            Text(phase).fontWeight(.medium)
                            Spacer()
                            Text(app.t("近 \(plan.days) 天 \(plan.recent) 条 · 更早 \(plan.earlier) 条",
                                       "Last \(plan.days) days \(plan.recent) · Earlier \(plan.earlier)"))
                                .foregroundStyle(Aizuri.secondary)
                        }.font(.callout).monospacedDigit()
                    }
                    ProgressView(value: Double(min(info.processed, info.total)), total: Double(info.total))
                    Text(
                        app.t(
                            "已提交 \(info.processed) / \(info.total) 条资料 · 涉及 \(info.created) 条记忆",
                            "\(info.processed) of \(info.total) events · \(info.created) memories affected"
                        )
                    )
                    .monospacedDigit().foregroundStyle(Aizuri.secondary)
                } else {
                    Text(
                        app.t(
                            "正在检查资料。仅整理已授权且已同步到本机的记录。",
                            "Checking locally synced, authorized records.")
                    )
                    .foregroundStyle(Aizuri.secondary)
                }
                if let missing = info?.missing, !missing.isEmpty {
                    Text(app.t("等待来源恢复 · ", "Waiting for sources · ") + missing.joined(separator: ", "))
                        .foregroundStyle(Aizuri.warning)
                }
            }
            .padding(18).printSurface(Aizuri.field)
            .task(id: app.home) {
                while !Task.isCancelled {
                    info = try? DreamingEngine.shared.firstProgress(app.home)
                    do { try await Task.sleep(for: .seconds(3)) } catch { break }
                }
            }
        }
    }
}

// A nonmodal notice belongs to the desk, not to the connector sheet that
// initiated the import. Deferring it must not acknowledge or run an offer.
extension OddotStore {
    var allowsDreamImportNotice: Bool {
        didCompleteFirstDream && firstDream?.stage == .authorized &&
            !firstRunning && !memoryReadOnly && firstPanel == nil && !firstReady &&
            !showSettings && !showLogin && !showSearch && !editSidebar && editTodo == nil &&
            workApproval == nil && weeklyPopup == nil && !reportArchive && dreamMessageID == nil &&
            !storageProblem && !voice.active && pending == nil && homeAccess == .full
    }
}

extension DreamImportOffer {
    // Resolve the exact account at display time. The stored title may have
    // been captured in another language, or before a source was removed.
    func displayTitle(in items: [ConnectorInfo], history: DreamHistory, english: Bool) -> String? {
        guard let current = items.first(where: { $0.id == source }),
              DreamImports([current]).changes(since: history).contains(source) else { return nil }
        let label = current.title(english).trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? (english ? "Connected source" : "已连接的来源") : label
    }
}

struct DreamImportNotice: View {
    @EnvironmentObject private var app: OddotStore
    @EnvironmentObject private var memories: MemoryStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.controlActiveState) private var activity
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ObservedObject private var runtime = DreamRuntime.shared
    @ObservedObject private var questions = AgentQuestions.shared
    @ObservedObject private var hub = ConnectorHub.shared
    @ObservedObject var tour: TourFlow

    private var visible: (offer: DreamImportOffer, title: String)? {
        guard let offer = runtime.importOffer, !runtime.busy, !runtime.paused, !hub.refreshing,
              phase == .active, activity == .key, app.allowsDreamImportNotice,
              tour.step == nil, questions.queue.isEmpty, NSApp?.modalWindow == nil,
              NSApp?.keyWindow?.attachedSheet == nil, NSApp?.keyWindow?.sheetParent == nil,
              let title = offer.displayTitle(in: hub.items, history: runtime.history, english: app.english)
        else { return nil }
        return (offer, title)
    }

    var body: some View {
        let presentation = visible
        VStack {
            if let (offer, title) = presentation {
                DreamImportOfferCard(offer: offer, source: title, english: app.english) { now in
                    // Another source may have replaced this card during a click.
                    guard visible?.offer == offer else { return }
                    // The runtime owns acknowledgement. A blocked request must remain retryable.
                    runtime.respondToImport(offer, runNow: now, app: app, memories: memories)
                }
                .id(offer.id)
                .transition(.opacity.combined(with: .offset(y: -5)))
                .padding(.top, 66).padding(.horizontal, 16)
            }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: presentation?.offer.id)
    }
}

struct DreamImportOfferCard: View {
    let offer: DreamImportOffer
    let source: String
    let english: Bool
    let respond: (Bool) -> Void
    @Environment(\.oddotStyle) private var style
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var scheme

    private var quantity: String {
        let number = offer.count.formatted(.number.locale(locale))
        return english ? "\(number) " + (offer.count == 1 ? "record" : "records") : "\(number) 条记录"
    }
    private var later: some View {
        Button(english ? "Organize later" : "稍后自动整理") { respond(false) }
            .buttonStyle(QuietPill(compact: true)).fixedSize().accessibilityIdentifier("dream.import.later")
    }
    private var now: some View {
        Button(english ? "Organize now" : "立即整理") { respond(true) }
            .buttonStyle(SheetPrimary()).fixedSize().accessibilityIdentifier("dream.import.now")
    }

    var body: some View {
        let flow = style == .flow
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(flow ? AnyShapeStyle(LinearGradient(colors: [.blue, .indigo, .purple],
                        startPoint: .bottomLeading, endPoint: .topTrailing)) : AnyShapeStyle(Aizuri.lake))
                    .frame(width: 36, height: 36)
                    .background(flow ? Color.indigo.opacity(0.12) : Aizuri.well,
                                in: .rect(cornerRadius: flow ? 18 : 7))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(english ? "New records imported" : "新资料已导入")
                        .font(.system(size: 15, weight: .semibold, design: flow ? .rounded : .default))
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text(verbatim: source)
                            Text("·").accessibilityHidden(true)
                            Text(verbatim: quantity).monospacedDigit()
                        }.fixedSize()
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: source).lineLimit(2).truncationMode(.middle)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: quantity).monospacedDigit().fixedSize()
                        }
                    }.font(.callout).foregroundStyle(Aizuri.secondary).help(source)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { respond(false) } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Aizuri.well, in: .rect(cornerRadius: flow ? 12 : 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Aizuri.secondary)
                .accessibilityIdentifier("dream.import.close")
                .accessibilityLabel(english ? "Close and organize later" : "关闭，稍后自动整理")
                .help(english ? "Close and organize later" : "关闭，稍后自动整理")
            }
            Text(english
                ? "These records are scheduled for later. Running now covers all authorized sources and uses your current model’s quota."
                : "默认按计划自动整理。立即整理会处理所有已授权来源的待整理资料，并使用当前模型的额度。")
                .font(.callout).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { AizuriRegister(); Spacer(minLength: 4); later; now }
                HStack(spacing: 8) { later; now }.fixedSize()
                VStack(alignment: .trailing, spacing: 8) { later; now }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16).frame(maxWidth: 388, alignment: .leading)
        .foregroundStyle(Aizuri.ink)
        .printSurface(Aizuri.surface, radius: flow ? 18 : 9, edge: flow ? Aizuri.rule : Aizuri.outline)
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.26 : 0.10), radius: flow ? 16 : 9, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dream.import.offer")
    }
}
