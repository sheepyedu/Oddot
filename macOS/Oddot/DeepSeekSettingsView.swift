import SwiftUI

/// The preferences host supplies navigation. This page owns its scroll area and sheets.
struct DeepSeekSettingsView: View {
    @EnvironmentObject private var app: OddotStore
    @State private var state = DeepSeekProviderStore.Snapshot()
    @State private var editing: DeepSeekProviderProfile?
    @State private var removal: DeepSeekProviderProfile?
    @State private var importing = false
    @State private var error: String?
    private let store = DeepSeekProviderStore.shared
    private func t(_ cn: String, _ en: String) -> String { app.t(cn, en) }

    var body: some View {
        if OddotEdition.isDeepSeek {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    activeCard
                    if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Aizuri.danger) }
                    profiles
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "lock.shield")
                        Text(t("配置仅保存在这台 Mac 上，密钥存放在系统钥匙串中。导入不会修改其他应用的设置。",
                               "Profiles stay on this Mac. Keys are stored in Keychain. Imports leave the original files unchanged."))
                            .fixedSize(horizontal: false, vertical: true)
                    }.font(.caption).foregroundStyle(Aizuri.caption)
                }.padding(3).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { state = store.snapshot }
            .onReceive(NotificationCenter.default.publisher(for: DeepSeekProviderStore.changed).receive(on: DispatchQueue.main)) { _ in state = store.snapshot }
            .sheet(item: $editing, onDismiss: reload) { profile in
                DeepSeekProfileEditor(profile: profile, existing: state.profiles.contains { $0.id == profile.id }, en: app.english)
            }
            .sheet(isPresented: $importing, onDismiss: reload) { DeepSeekImportSheet(en: app.english) }
            .alert(t("删除配置？", "Delete profile?"), isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }
            ), presenting: removal) { value in
                Button(t("删除", "Delete"), role: .destructive) { update { try store.delete(value.id) } }
                Button(t("取消", "Cancel"), role: .cancel) {}
            } message: { value in
                Text(t("将同时删除“\(value.name)”在钥匙串中的密钥。", "This also removes the Keychain entry for \(value.name).")
                     + (state.activeID == value.id ? t("首页和整理将暂停，直到你启用其他配置。", " Home and Dreaming will pause until you select another profile.") : ""))
            }
        }
    }

    private func reload() { state = store.snapshot; error = nil }
    private func update(_ action: () throws -> Void) {
        do { try action(); reload() }
        catch { self.error = ((error as? DeepSeekProfileError) ?? .invalid).message(app.english) }
    }

    private var activeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "waveform.path.ecg").font(.title3).foregroundStyle(app.accent)
                Text(t("当前服务", "Active provider")).font(.headline)
                Spacer()
                if let active = state.active {
                    Text(verbatim: active.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    DeepSeekBadge(value: active.wireFormat.badge)
                } else {
                    Text(t("尚未启用配置", "No active profile")).foregroundStyle(Aizuri.secondary)
                }
            }
            if let active = state.active {
                DeepSeekModelSelector(model: active.model, en: app.english) { model in
                    var revised = active
                    revised.model = model
                    update { try store.save(revised) }
                }.id(active.id)
                Text(verbatim: t("当前使用 · ", "In use · ") + active.model).font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Aizuri.secondary).textSelection(.enabled)
            }
            if DeepSeekHarness.claudePath == nil {
                Label(t("未找到可执行的 claude 命令。请安装 Claude Code CLI，首页和整理需要该客户端。",
                        "Install the Claude Code CLI. Home and Dreaming require an executable claude command."),
                      systemImage: "exclamationmark.circle").foregroundStyle(Aizuri.warning)
            } else {
                Label(t("本机 Claude Code CLI 已就绪", "Local Claude Code CLI is ready"), systemImage: "checkmark.circle")
            }
            if state.active != nil && !DeepSeekHarness.isConfigured {
                Text(t("无法读取所选配置的密钥，请检查钥匙串。", "Check Keychain access for the selected profile."))
                    .foregroundStyle(Aizuri.warning)
            }
            DisclosureGroup(t("推荐使用 DeepSeek 1214", "Recommended · DeepSeek 1214")) {
                Text(verbatim: DeepSeekHarness.defaultModel1214).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                Text(t("该版本已针对 Oddot 记忆整理（Dreaming 2.0）与对话工具调用专项优化。在这里切换模型后，主对话固定使用所选模型，Work 内可独立切换。",
                       "Tuned for Oddot memory organization (Dreaming 2.0) and tool calls. Choose the Home model here. You can switch models independently in Work."))
                    .font(.callout).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Aizuri.well, in: .rect(cornerRadius: 8))
        }.sheetInset()
    }

    private var profiles: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(t("服务配置", "Profiles")).font(.headline)
                Text("\(state.profiles.count)").monospacedDigit().foregroundStyle(Aizuri.caption)
                Spacer()
                Button { importing = true } label: {
                    Label(t("本机导入", "Import local"), systemImage: "square.and.arrow.down")
                }.accessibilityIdentifier("deepseek.import")
                Menu {
                    ForEach(DeepSeekPreset.allCases) { preset in
                        let value = preset.profile(app.english)
                        Button {
                            editing = value
                        } label: {
                            if preset == .ark {
                                Label(value.name + t(" · 推荐 · Messages", " · Recommended · Messages"), systemImage: "star")
                            } else { Text(verbatim: value.name) }
                        }
                    }
                } label: { Label(t("添加配置", "Add profile"), systemImage: "plus") }
                .fixedSize().accessibilityIdentifier("deepseek.add")
            }
            if state.profiles.isEmpty {
                Divider()
                Text(t("可从火山方舟预设开始，或导入 DSH、Claude Code、Codex 和环境变量中的 API 配置。",
                       "Start with Volcengine Ark or import a local API profile from DSH, Claude Code, Codex or the environment."))
                    .font(.callout).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                Button(t("设置火山方舟", "Set up Volcengine Ark")) { editing = DeepSeekPreset.ark.profile(app.english) }
                    .buttonStyle(.borderedProminent)
            }
            ForEach(state.profiles) { profile in
                Divider()
                profileRow(profile)
            }
        }.sheetInset()
    }

    private func profileRow(_ profile: DeepSeekProviderProfile) -> some View {
        let active = profile.id == state.activeID
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { update { try store.activate(profile.id) } } label: {
                    HStack(spacing: 7) {
                        Image(systemName: active ? "checkmark.circle.fill" : "circle").foregroundStyle(active ? app.accent : Aizuri.caption)
                        Text(verbatim: profile.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(t("设为当前服务", "Activate profile"))
                    .accessibilityValue(active ? t("使用中", "Active") : t("未启用", "Inactive"))
                DeepSeekBadge(value: profile.wireFormat.badge)
                Spacer(minLength: 0)
                if !active {
                    Button(t("启用", "Use")) { update { try store.activate(profile.id) } }.buttonStyle(.borderless)
                }
                Button { editing = profile } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless).help(t("编辑", "Edit")).accessibilityLabel(t("编辑", "Edit"))
                Menu {
                    Button(t("复制配置", "Duplicate")) { update { try store.duplicate(profile.id, english: app.english) } }
                    Divider()
                    Button(t("删除配置", "Delete"), role: .destructive) { removal = profile }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(t("更多操作", "More actions"))
            }
            Text(verbatim: profile.baseURL).lineLimit(1).truncationMode(.middle)
                .font(.caption).foregroundStyle(Aizuri.secondary).textSelection(.enabled)
            Text(verbatim: profile.model + "  ·  " + profile.keySource.title(app.english))
                .font(.caption).foregroundStyle(Aizuri.caption).lineLimit(2)
            DeepSeekTestButton(profile: profile, key: "", en: app.english)
        }
    }
}

private struct DeepSeekBadge: View {
    let value: String
    var body: some View {
        Text(verbatim: value).font(.caption.weight(.semibold)).foregroundStyle(Aizuri.jade)
            .padding(.horizontal, 8).padding(.vertical, 3).background(Aizuri.well, in: Capsule()).fixedSize()
    }
}

private struct DeepSeekModelSelector: View {
    let model: String
    let en: Bool
    var draft = false
    let select: (String) -> Void
    @State private var custom: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(en ? "Model" : "模型", selection: Binding(
                get: { custom != nil || !DeepSeekModel.choices.contains(where: { $0.id == model }) ? "" : model },
                set: { value in
                    if value.isEmpty { custom = ""; if draft { select("") } }
                    else { custom = nil; select(value) }
                })
            ) {
                ForEach(DeepSeekModel.choices) { item in
                    Text(verbatim: item.title + (item.recommended ? (en ? "  ★ Recommended" : "  ★ 推荐") : "")).tag(item.id)
                }
                Text(en ? "Custom model ID" : "自定义模型 ID").tag("")
            }.accessibilityIdentifier("deepseek.model")
            if custom != nil || !DeepSeekModel.choices.contains(where: { $0.id == model }) {
                if !draft && custom != nil && custom != model {
                    Text(en ? "Pending · Apply before leaving this page" : "待应用 · 离开此页前请点击应用").font(.caption).foregroundStyle(Aizuri.warning)
                }
                HStack {
                    TextField(en ? "Model ID" : "模型 ID", text: Binding(get: { custom ?? model }, set: {
                        custom = $0
                        if draft { select($0) }
                    })).insetField()
                    if !draft {
                        Button(en ? "Apply" : "应用") {
                            if let custom { select(custom) }
                        }.disabled(custom == nil || custom == model || !WorkOptions.valid(custom ?? ""))
                            .onChange(of: model) { _, next in if next == custom { custom = nil } }
                    }
                }
            }
        }
    }
}

private struct DeepSeekTestButton: View {
    let profile: DeepSeekProviderProfile
    let key: String
    let en: Bool
    @State private var task: Task<Void, Never>?
    @State private var result: DeepSeekConnectionResult?
    private func reset() { task?.cancel(); task = nil; result = nil }
    var body: some View {
        HStack(spacing: 8) {
            Button {
                result = nil
                task = Task {
                    let value = await DeepSeekProviderStore.shared.testConnection(profile: profile, apiKey: key)
                    guard !Task.isCancelled else { return }
                    result = value
                    task = nil
                }
            } label: { Label(en ? "Test connection" : "测试连接", systemImage: "antenna.radiowaves.left.and.right") }
            .buttonStyle(.borderless).disabled(task != nil).accessibilityIdentifier("deepseek.test")
            if task != nil { ProgressView().controlSize(.mini) }
            if let result {
                Text(verbatim: result.message(en)).font(.caption.monospacedDigit())
                    .foregroundStyle(result.passed ? Aizuri.jade : Aizuri.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: profile) { _, _ in reset() }
        .onChange(of: key) { _, _ in reset() }
        .onDisappear { reset() }
    }
}

private struct DeepSeekProfileEditor: View {
    @State var profile: DeepSeekProviderProfile
    let existing: Bool
    let en: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var error: String?
    private func t(_ cn: String, _ us: String) -> String { en ? us : cn }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(existing ? t("编辑配置", "Edit profile") : t("添加配置", "Add profile"), "slider.horizontal.3")
            VStack(alignment: .leading, spacing: 12) {
                LabeledContent(t("名称", "Name")) {
                    TextField(t("服务名称", "Provider name"), text: $profile.name).insetField()
                }
                Picker(t("协议", "Protocol"), selection: Binding(get: { profile.wireFormat }, set: { profile.selectWire($0) })) {
                    ForEach(DeepSeekWireFormat.allCases) { format in Text(verbatim: format.title).tag(format) }
                }
                LabeledContent(t("地址", "Base URL")) {
                    TextField("https://…", text: $profile.baseURL).insetField()
                }
                if let url = try? profile.wireFormat.endpoint(profile.baseURL) {
                    if let host = url.host {
                        Text(t("密钥接收主机 · ", "Key recipient · ") + host).textSelection(.enabled)
                        if profile.wireFormat != .anthropicMessages && url.path.contains("/anthropic/") {
                            Text(t("地址含 Messages 路径，请核对协议。", "Check the protocol. This URL contains a Messages path."))
                                .foregroundStyle(Aizuri.warning)
                        }
                    }
                    Text(verbatim: "POST  " + url.absoluteString).font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Aizuri.caption).lineLimit(2).truncationMode(.middle)
                }
                Divider()
                Picker(t("密钥来源（仅备注）", "Key source (label only)"), selection: $profile.keySource) {
                    ForEach(DeepSeekKeySource.allCases.filter { $0 != .imported || profile.importedOrigin != nil }, id: \.self) {
                        Text(verbatim: $0.title(en)).tag($0)
                    }
                }.pickerStyle(.menu)
                SecureField(existing ? t("留空保留原密钥，更换地址需重新输入", "Leave blank to keep key, re-enter for a new URL") : "API Key",
                            text: $key).insetField().accessibilityIdentifier("deepseek.key")
                Text(t("密钥仅存放在本机钥匙串中。测试连接会向所填地址发送一条简短请求。",
                       "Keys stay in Keychain. Testing sends a small request to the specified endpoint."))
                    .font(.caption).foregroundStyle(Aizuri.caption).fixedSize(horizontal: false, vertical: true)
                Divider()
                DeepSeekModelSelector(model: profile.model, en: en, draft: true) { profile.model = $0 }
                DeepSeekTestButton(profile: profile, key: key, en: en)
            }.sheetInset()
            if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Aizuri.danger) }
            HStack {
                Spacer()
                Button(t("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("保存", "Save")) {
                    do {
                        if profile.keySource != .imported { profile.importedOrigin = nil }
                        try DeepSeekProviderStore.shared.save(profile, apiKey: key)
                        key = ""
                        dismiss()
                    } catch { self.error = ((error as? DeepSeekProfileError) ?? .invalid).message(en) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 496).sheetTint()
    }
}

private struct DeepSeekImportSheet: View {
    let en: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var found: [DiscoveredAPIConfig]?
    @State private var imported = Set<UUID>()
    @State private var error: String?
    private func t(_ cn: String, _ us: String) -> String { en ? us : cn }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetHeading(t("从本机导入", "Import local profiles"), "square.and.arrow.down")
            Text(t("只读扫描 DSH、Claude Code、Codex 与环境变量。请核对目标地址，导入后可在配置列表中启用。",
                   "Reads DSH, Claude Code, Codex and environment variables locally. Check each endpoint before importing."))
                .foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                if let found {
                    if found.isEmpty {
                        ContentUnavailableView(t("未找到可用的 API Key", "No API keys found"), systemImage: "key")
                    }
                    ForEach(found) { entry in
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    DeepSeekBadge(value: entry.wireFormat.badge)
                                    Text(verbatim: entry.source).font(.callout.weight(.medium)).lineLimit(2)
                                }
                                Text(verbatim: entry.baseURL).font(.caption).foregroundStyle(Aizuri.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(verbatim: entry.maskedKey + "  ·  " + entry.model)
                                    .font(.system(.caption, design: .monospaced)).foregroundStyle(Aizuri.caption)
                            }
                            Spacer(minLength: 2)
                            if imported.contains(entry.id) || DeepSeekProviderStore.shared.alreadyImported(entry) {
                                Label(t("已导入", "Added"), systemImage: "checkmark").foregroundStyle(Aizuri.jade)
                            } else {
                                Button(t("导入", "Import")) {
                                    do {
                                        try DeepSeekProviderStore.shared.importConfig(entry)
                                        imported.insert(entry.id)
                                        error = nil
                                    } catch { self.error = ((error as? DeepSeekProfileError) ?? .invalid).message(en) }
                                }
                            }
                        }.sheetInset(11)
                    }
                } else { ProgressView().controlSize(.small) }
            }
            if let error { Text(verbatim: error).foregroundStyle(Aizuri.danger) }
            HStack {
                Spacer()
                Button(t("完成", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 512, height: 454).sheetTint()
            .task {
                let values = await Task.detached(priority: .userInitiated) {
                    DeepSeekProviderStore.shared.discoverLocalConfigs()
                }.value
                if !Task.isCancelled { found = values }
            }
    }
}
