import SwiftUI

/// 设置根页的入口，状态随开关变化。
struct WebSearchSettingsLink: View {
    @Environment(AIService.self) private var ai
    @State private var detail = ""

    var body: some View {
        NavigationLink(value: SettingsRoute.webSearch) {
            SettingsSummaryRow(item: .webSearch, title: "联网搜索", detail: detail)
        }
        .accessibilityIdentifier("settings-web-search")
        .onAppear {
            detail = switch ai.webSearch.consent {
            case .enabled: "已开启 · \(ai.webSearch.kind.title)"
            case .disabled: "已关闭"
            case .undetermined: "首次使用时询问"
            }
        }
    }
}

struct WebSearchSettingsView: View {
    private enum TestState {
        case idle, running
        case done([WebSearchResult])
        case failed(String)
    }

    @Environment(AIService.self) private var ai
    @Environment(\.dismiss) private var dismiss
    /// 从聊天里的授权询问进入时，保存即开启。
    var isConsentFlow = false
    @State private var consent = WebSearchConsent.undetermined
    @State private var saved = WebSearchConfiguration(kind: .deepSeek, endpoint: "", key: "", parameters: "")
    @State private var draft = WebSearchConfiguration(kind: .deepSeek, endpoint: "", key: "", parameters: "")
    @State private var isLoaded = false
    @State private var showsKey = false
    @State private var errorMessage: String?
    @State private var test = TestState.idle
    @State private var testTask: Task<Void, Never>?

    private var service: WebSearchService {
        ai.webSearch
    }

    private var hasChanges: Bool {
        isLoaded && draft != saved
    }

    private var isTesting: Bool {
        if case .running = test {
            true
        } else {
            false
        }
    }

    var body: some View {
        Form {
            Group {
                toggleSection
                providerSection
                connectionSection
                parameterSection
                testSection
            }
            .listRowBackground(AppTheme.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .appPageBackground()
        .navigationTitle("联网搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isConsentFlow {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            if hasChanges {
                ToolbarItem(placement: .confirmationAction) {
                    Button(isConsentFlow ? "保存并开启" : "保存") {
                        if save(enabling: isConsentFlow) {
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("web-search-save")
                }
            }
        }
        .onAppear {
            guard !isLoaded else { return }
            load()
        }
        .onChange(of: draft) {
            if isLoaded, !isTesting {
                test = .idle
            }
        }
        .onDisappear { testTask?.cancel() }
        .alert("未能保存", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var toggleSection: some View {
        Section {
            Toggle("允许教练联网搜索", isOn: Binding(get: { consent == .enabled }, set: setEnabled))
                .appToggleStyle()
                .accessibilityIdentifier("web-search-toggle")
        } footer: {
            Text((consent == .undetermined && !isConsentFlow ? "教练第一次需要搜索时会先问你。" : "")
                + "只发送教练生成的通用搜索词和下面的搜索参数，不附带你的原话、记录、位置或照片。搜索词由供应商按其政策处理。开启「后台持续处理」时不可用。")
        }
    }

    private var providerSection: some View {
        Section("供应商") {
            ForEach(WebSearchProviderKind.allCases) { kind in
                Button {
                    select(kind)
                } label: {
                    HStack(spacing: 12) {
                        Group {
                            if let logo = kind.logoAsset {
                                Image(logo).resizable().scaledToFit()
                            } else {
                                Image(systemName: kind.systemImage).foregroundStyle(SettingsHomeItem.webSearch.tone.accent)
                            }
                        }
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                            Text(kind == .deepSeek ? "使用 DeepSeek 开放平台的 API Key" : "接入与 Tavily 搜索接口相同的服务")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if draft.kind == kind {
                            Image(systemName: "checkmark").foregroundStyle(AppTheme.accent).accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(AppTheme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(draft.kind == kind ? .isSelected : [])
                .accessibilityIdentifier("web-search-provider-\(kind.rawValue)")
            }
        }
    }

    private var connectionSection: some View {
        let reuses = isLoaded && service.reusesModelKey(draft)
        return Section {
            TextField("搜索地址", text: $draft.endpoint)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityLabel("搜索地址")
            HStack {
                Group {
                    if showsKey {
                        TextField("API Key", text: $draft.key)
                    } else {
                        SecureField(reuses ? "已使用 LLM 配置中的 Key" : "API Key", text: $draft.key)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("API Key")
                .accessibilityIdentifier("web-search-key")
                Button {
                    showsKey.toggle()
                } label: {
                    Image(systemName: showsKey ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(showsKey ? "隐藏 API Key" : "显示 API Key")
            }
        } header: {
            Text("地址与凭据")
        } footer: {
            Text(reuses ? "留空时使用「LLM 配置」里的 DeepSeek API Key。" : "地址需以 https:// 开头。API Key 只保存在本机钥匙串。")
        }
    }

    private var parameterSection: some View {
        Section {
            JSONEditorView(text: $draft.parameters, minHeight: 110)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            if !AIExtraConfig.jsonEquals(draft.parameters, draft.kind.defaultParameters) {
                Button("恢复默认参数") { draft.parameters = draft.kind.defaultParameters }
            }
        } header: {
            Text("搜索参数")
        } footer: {
            Text("通常不用修改。可以调整返回条数和是否带正文。搜索词由教练填写，这里不能写搜索词、原话、位置、搜索类型或密钥。")
        }
    }

    private var testSection: some View {
        Section {
            Button(action: runTest) {
                HStack {
                    Text(isTesting ? "正在搜索…" : "测试一下")
                    if isTesting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isTesting)
            .accessibilityIdentifier("web-search-test")
            switch test {
            case .idle, .running: EmptyView()
            case let .done(results):
                Label(results.isEmpty ? "连接成功，但没有返回结果" : "连接成功，返回 \(results.count) 条结果", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.success)
                ForEach(Array(results.prefix(3).enumerated()), id: \.offset) { _, result in
                    WebSearchSourceLink(source: result)
                }
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.warning)
            }
        } footer: {
            Text("用当前填写的内容搜索一次「\(Self.sampleQuery)」，可能产生一次搜索费用。")
        }
    }

    private static let sampleQuery = "深蹲 动作要领"

    private func load() {
        consent = service.consent
        saved = service.configuration()
        draft = saved
        isLoaded = true
    }

    private func select(_ kind: WebSearchProviderKind) {
        guard kind != draft.kind else { return }
        testTask?.cancel()
        test = .idle
        draft = service.configuration(for: kind)
    }

    private func setEnabled(_ enabled: Bool) {
        if enabled {
            if save(enabling: true), isConsentFlow {
                dismiss()
            }
        } else {
            service.disable()
            consent = service.consent
        }
    }

    private func save(enabling: Bool) -> Bool {
        do {
            try service.save(draft, enabling: enabling)
            load()
            return true
        } catch {
            errorMessage = AppErrorMessage.message(for: error, operation: .configuration)
            return false
        }
    }

    private func runTest() {
        let configuration = draft
        test = .running
        testTask = Task {
            let outcome: TestState
            do {
                outcome = try await .done(service.search(Self.sampleQuery, configuration: configuration))
            } catch is CancellationError {
                outcome = .idle
            } catch {
                outcome = .failed(AppErrorMessage.message(for: error, operation: .configuration))
            }
            test = configuration == draft ? outcome : .idle
        }
    }
}

struct WebSearchSourceLink: View {
    let source: WebSearchResult

    var body: some View {
        if let url = URL(string: source.url) {
            Link(destination: url) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "link")
                        .font(.caption)
                        .foregroundStyle(AppTheme.bodyAccent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.title)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.accent)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let site = source.site {
                            Text(site).font(.caption).foregroundStyle(AppTheme.accent.opacity(0.7)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.accent.opacity(0.7))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: AppTheme.minimumTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(source.title)，\(source.site ?? "")")
            .accessibilityHint("在浏览器中打开")
            .accessibilityIdentifier("web-search-source")
        }
    }
}

struct WebSearchSourcesView: View {
    let sources: [WebSearchResult]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                if index > 0 {
                    Divider()
                }
                WebSearchSourceLink(source: source).padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 10)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
