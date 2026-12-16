import DynamicStoryCore
import SwiftUI

/// Native macOS Settings window (⌘,) organized in three authentic toolbar tabs:
/// 1. General (Language & Preview)
/// 2. Storyteller (Director LLM — OpenAI-compatible presets + Other/Custom)
/// 3. Image Model (Multi-provider image generation — Gemini, OpenAI, Other/Custom)
struct SettingsView: View {
    @Bindable var store: WorkspaceStore

    @State private var keyInputs: [CredentialAccount: String] = [:]
    @State private var savedKeys: [CredentialAccount: String] = [:]
    @State private var revealedAccounts: Set<CredentialAccount> = []
    @State private var isEditingCustomStorytellerModel: Bool = false
    @State private var isEditingCustomImageModel: Bool = false

    private static let customModelSentinel = "__dsw_custom_model__"

    var body: some View {
        TabView(selection: $store.selectedSettingsTab) {
            generalTab
                .tabItem {
                    Label(store.t("通用", "General"), systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            storytellerTab
                .tabItem {
                    Label(store.t("编剧模型", "Storyteller"), systemImage: "text.book.closed")
                }
                .tag(SettingsTab.storyteller)

            imageModelTab
                .tabItem {
                    Label(store.t("生图模型", "Image Model"), systemImage: "paintbrush.pointed")
                }
                .tag(SettingsTab.image)
        }
        .frame(width: 600, height: settingsWindowHeight)
        .animation(.snappy(duration: 0.2), value: store.selectedSettingsTab)
        .overlay(alignment: .bottom) {
            if let msg = store.settingsStatusMessage {
                HStack(spacing: 8) {
                    Image(systemName: store.settingsStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(store.settingsStatusIsError ? .red : .green)
                    Text(msg)
                        .font(.callout)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .studioGlassCapsule(tint: store.settingsStatusIsError ? .red.opacity(0.16) : nil)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear { store.refreshCredentialStatuses() }
        .onChange(of: store.storytellerBaseURL) { resetCredentialField(.storyteller) }
        .onChange(of: store.imageBaseURL) { resetCredentialField(store.imagePreset.credentialAccount) }
        .onChange(of: store.imagePreset) { old, new in
            resetCredentialField(old.credentialAccount)
            resetCredentialField(new.credentialAccount)
        }
        .onChange(of: store.storytellerPreset) { resetCredentialField(.storyteller) }
        .onDisappear {
            keyInputs.removeAll()
            savedKeys.removeAll()
            revealedAccounts.removeAll()
        }
    }

    private func resetCredentialField(_ account: CredentialAccount) {
        keyInputs[account] = nil
        savedKeys[account] = nil
        revealedAccounts.remove(account)
        store.endpointChanged(account)
    }

    private var settingsWindowHeight: CGFloat {
        switch store.selectedSettingsTab {
        case .general: return 530
        case .storyteller: return isEditingCustomStorytellerModel ? 510 : 470
        case .image: return isEditingCustomImageModel ? 550 : 510
        }
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        Form {
            Section {
                LabeledContent(store.t("界面语言", "Language")) {
                    Picker("", selection: $store.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayTitle(in: store.appLanguage)).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 280)
                }
            } header: {
                Text(store.t("语言与外观", "Language"))
            } footer: {
                Text(store.t(
                    "切换语言后所有窗口与菜单即时生效，无需重启应用。",
                    "Updates immediately across all windows and menus without restarting."
                ))
            }

            Section {
                Toggle(
                    store.t("显示桌面安全区参考线（刘海 / 菜单栏 / 程序坞）", "Show desktop safe area guides (Notch / Menu Bar / Dock)"),
                    isOn: $store.showSafeAreaOverlay
                )

                Picker(store.t("全天预览播放时长", "Day Cycle Duration"), selection: $store.playbackDurationSeconds) {
                    Text(store.t("6 秒（快速）", "6s (Fast)")).tag(6.0)
                    Text(store.t("8 秒（标准）", "8s (Standard)")).tag(8.0)
                    Text(store.t("12 秒（舒缓）", "12s (Smooth)")).tag(12.0)
                    Text(store.t("18 秒（慢赏）", "18s (Slow)")).tag(18.0)
                }
            } header: {
                Text(store.t("预览工作台", "Studio Preview"))
            }

            Section {
                Text(store.t("打开项目、预览、检查和导出都在本机完成。示例副本保存在本机的应用支持目录，项目文件可在访达中查看。未集成使用统计。",
                             "Projects, previews, checks and exports stay on this Mac. Example copies live in Application Support. No analytics are collected."))
                Text(store.t("保存并验证密钥时会联系所选服务。编剧发送文字，绘制还会发送确认页列出的图片，原图可能含位置等元数据。请先核对服务地址、费用和隐私条款。",
                             "Saving and verifying a key contacts the selected service. Writing sends text. Drawing can also send listed images, including embedded metadata. Check the address, pricing and privacy terms first."))
            } header: {
                Text(store.t("数据与隐私", "Data & Privacy"))
            }
            .font(.callout)

            Section {
                LabeledContent(store.t("最近打开的项目", "Recent Projects")) {
                    Button(store.t("清除历史记录", "Clear History")) {
                        store.clearRecentProjects()
                    }
                    .disabled(store.recentProjects.isEmpty)
                }
            } header: {
                Text(store.t("项目记录", "History"))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 2: Storyteller (Director LLM)

    private var storytellerTab: some View {
        let choices = store.storytellerModelChoices()
        let isRefreshing = store.verifyingAccounts.contains(.storyteller)
            || (store.storytellerPreset == .gemini && store.verifyingAccounts.contains(.gemini))

        return Form {
            Section {
                Picker(store.t("服务商", "Provider"), selection: Binding(
                    get: { store.storytellerPreset },
                    set: {
                        isEditingCustomStorytellerModel = false
                        store.applyStorytellerPreset($0)
                    }
                )) {
                    ForEach(StorytellerPreset.allCases) { preset in
                        Text(preset.displayName(in: store.appLanguage)).tag(preset)
                    }
                }

                LabeledContent(store.t("接口地址", "Base URL")) {
                    TextField(
                        "",
                        text: $store.storytellerBaseURL,
                        prompt: Text("https://api.example.com/v1")
                    )
                    .studioFormInputField(width: 340)
                }

                modelPickerRow(
                    label: store.t("模型名称", "Model"),
                    selection: $store.storytellerModel,
                    options: choices.models,
                    isLive: choices.isLive,
                    isRefreshing: isRefreshing,
                    groupImageCapable: false,
                    isCustomMode: $isEditingCustomStorytellerModel,
                    customPlaceholder: store.storytellerPreset.defaultModel.isEmpty ? "model-id" : store.storytellerPreset.defaultModel,
                    onRefresh: {
                        store.verifyCredential(for: .storyteller, announceToast: true)
                    }
                )
            } header: {
                Text(store.t("编剧总控（分镜与剧情策划）", "Storyteller Director (Storyboard LLM)"))
            } footer: {
                if choices.isLive {
                    Text(store.t(
                        "已从当前 API 自动拉取 \(choices.models.count) 个可用编剧模型，直接从下拉菜单选择即可。",
                        "Loaded \(choices.models.count) available storyteller models directly from your API."
                    ))
                } else {
                    Text(store.t(
                        "兼容所有 OpenAI Chat Completions 协议模型。保存 API 密钥后将自动拉取账号下全部可用模型供选择。",
                        "Works with any OpenAI Chat Completions endpoint. Save your API key to automatically load all available models."
                    ))
                }
            }

            credentialSection(
                account: .storyteller,
                headerTitle: store.t("编剧 API 密钥", "Storyteller API Key"),
                placeholder: store.t("输入当前地址的编剧密钥", "Enter the key for this endpoint"),
                footerText: store.t(
                    "密钥按地址保存在钥匙串。保存时会联网验证。仅在 Gemini 或 OpenAI 官方地址可复用同服务的生图密钥。旧版独立编剧密钥请重新保存。",
                    "Saving verifies the key online and binds it to this address in Keychain. Official Google and OpenAI endpoints can reuse their own image key. Re-enter older standalone storyteller keys."
                )
            )
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 3: Image Model (Multi-Provider Artist)

    private var imageModelTab: some View {
        let preset = store.imagePreset
        let choices = store.imageModelChoices()
        let isRefreshing = store.verifyingAccounts.contains(preset.credentialAccount)

        return Form {
            Section {
                Picker(store.t("生图服务商", "Image Provider"), selection: Binding(
                    get: { store.imagePreset },
                    set: {
                        isEditingCustomImageModel = false
                        store.applyImagePreset($0)
                    }
                )) {
                    ForEach(ImageProviderPreset.allCases) { item in
                        Text(item.displayName(in: store.appLanguage)).tag(item)
                    }
                }

                modelPickerRow(
                    label: store.t("生图模型", "Image Model"),
                    selection: $store.imageModel,
                    options: choices.models,
                    isLive: choices.isLive,
                    isRefreshing: isRefreshing,
                    groupImageCapable: true,
                    isCustomMode: $isEditingCustomImageModel,
                    customPlaceholder: preset.defaultModel.isEmpty ? "e.g. gpt-image-2 / flux-pro" : preset.defaultModel,
                    onRefresh: {
                        store.verifyCredential(for: preset.credentialAccount, announceToast: true)
                    }
                )

                if preset == .gemini {
                    Picker(store.t("接口协议", "API Style"), selection: $store.imageGeminiAPIStyle) {
                        Text(store.t("官方 Interactions API（推荐）", "Official Interactions API (Recommended)")).tag(GeminiAPIStyle.interactions)
                        Text(store.t("经典 generateContent（兼容中转）", "Classic generateContent (Proxy)")).tag(GeminiAPIStyle.generateContent)
                    }

                    LabeledContent(store.t("代理地址（可选）", "Custom Base URL")) {
                        TextField(
                            "",
                            text: $store.imageBaseURL,
                            prompt: Text(GeminiImageProvider.defaultBaseURL)
                        )
                        .studioFormInputField(width: 340)
                    }
                } else {
                    LabeledContent(store.t("接口地址", "Base URL")) {
                        TextField(
                            "",
                            text: $store.imageBaseURL,
                            prompt: Text(preset == .openai ? OpenAIImageProvider.defaultBaseURL : "https://your-api-gateway/v1")
                        )
                        .studioFormInputField(width: 340)
                    }
                }
            } header: {
                Text(store.t("画师引擎配置", "Image Generator"))
            } footer: {
                if choices.isLive {
                    Text(store.t(
                        "已从当前 API 自动拉取 \(choices.models.count) 个可用模型（推荐生图模型已置顶），可点击刷新按钮更新。",
                        "Loaded \(choices.models.count) live models from your API (recommended image models listed first)."
                    ))
                } else if preset == .other {
                    Text(store.t(
                        "「其他」支持所有兼容 OpenAI Images / Edits 协议的第三方生图服务或自建网关；填写地址并保存密钥后将自动拉取可用模型。",
                        "Other supports any OpenAI Images / Edits compatible gateway; save your key to load available models."
                    ))
                } else if preset == .gemini {
                    Text(store.t(
                        "Gemini 原生支持多图参考编辑与 1K/2K/4K 高清直出；保存密钥后自动拉取账号下全部可用模型。",
                        "Gemini supports multi-reference editing and 1K/2K/4K output. Save your key to load available models."
                    ))
                } else {
                    Text(store.t(
                        "支持 OpenAI 官方 Images / Edits 接口及兼容中转地址；保存密钥后自动拉取可用模型。",
                        "Supports OpenAI Images / Edits and compatible gateways. Save your key to load available models."
                    ))
                }
            }

            credentialSection(
                account: preset.credentialAccount,
                headerTitle: store.t("当前服务商 API 密钥", "Provider API Key"),
                placeholder: store.t("粘贴该服务商的 API Key", "Paste your API Key for this provider"),
                footerText: store.t(
                    "保存时联网验证，并将密钥与此地址绑定。旧版自定义接口的密钥需在此重新保存。",
                    "Saving verifies online and binds the key to this endpoint. Re-enter keys for custom endpoints saved before v0.9."
                )
            )
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Reusable Native Live-Model Dropdown Picker

    @ViewBuilder
    private func modelPickerRow(
        label: String,
        selection: Binding<String>,
        options: [ProviderModelOption],
        isLive: Bool,
        isRefreshing: Bool,
        groupImageCapable: Bool,
        isCustomMode: Binding<Bool>,
        customPlaceholder: String,
        onRefresh: @escaping () -> Void
    ) -> some View {
        let currentValue = selection.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let knownIDs = Set(options.map(\.id))
        let hasCurrentOutsideList = !currentValue.isEmpty && !knownIDs.contains(currentValue)

        let pickerBinding = Binding<String>(
            get: {
                if isCustomMode.wrappedValue {
                    return Self.customModelSentinel
                }
                if !currentValue.isEmpty {
                    return currentValue
                }
                return options.first?.id ?? Self.customModelSentinel
            },
            set: { picked in
                if picked == Self.customModelSentinel {
                    isCustomMode.wrappedValue = true
                } else {
                    isCustomMode.wrappedValue = false
                    selection.wrappedValue = picked
                }
            }
        )

        LabeledContent(label) {
            HStack(spacing: 6) {
                Picker("", selection: pickerBinding) {
                    if hasCurrentOutsideList {
                        Text(currentValue).tag(currentValue)
                        Divider()
                    }

                    if groupImageCapable {
                        let imageModels = options.filter(\.isImageCapable)
                        let otherModels = options.filter { !$0.isImageCapable }
                        if !imageModels.isEmpty {
                            Section(store.t("推荐生图模型", "Recommended Image Models")) {
                                ForEach(imageModels) { item in
                                    Text(item.menuLabel).tag(item.id)
                                }
                            }
                        }
                        if !otherModels.isEmpty {
                            Section(isLive ? store.t("API 返回的其他模型", "Other Available Models") : store.t("其他模型", "Other Models")) {
                                ForEach(otherModels) { item in
                                    Text(item.menuLabel).tag(item.id)
                                }
                            }
                        }
                    } else if !options.isEmpty {
                        Section(isLive ? store.t("API 可用模型", "Available from API") : store.t("常用预设模型", "Common Presets")) {
                            ForEach(options) { item in
                                Text(item.menuLabel).tag(item.id)
                            }
                        }
                    }

                    Divider()
                    Text(store.t("手动输入其他模型 ID…", "Custom Model ID…"))
                        .tag(Self.customModelSentinel)
                }
                .labelsHidden()
                .frame(maxWidth: 308, alignment: .trailing)

                Button(action: onRefresh) {
                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 16, height: 16)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isRefreshing)
                .help(store.t("重新拉取该 API 下的可用模型", "Refresh available models from this API"))
            }
        }

        if isCustomMode.wrappedValue {
            LabeledContent(store.t("自定义模型 ID", "Custom Model ID")) {
                TextField(
                    "",
                    text: selection,
                    prompt: Text(customPlaceholder)
                )
                .studioFormInputField(width: 340)
            }
        }
    }

    // MARK: - Reusable Native Keychain Credential Section

    private func credentialSection(
        account: CredentialAccount,
        headerTitle: String,
        placeholder: String,
        footerText: String
    ) -> some View {
        let status = store.credentialStatuses.first(where: { $0.account == account })
        let isConfigured = status?.configured ?? false
        let isVerifying = store.verifyingAccounts.contains(account)
        let verification = store.credentialVerifications[account]
        let isRevealed = revealedAccounts.contains(account)
        let isBound = store.storedCredentialAccounts.contains(account)
        let isValidEndpoint = (try? store.endpointCredentials(for: account)) != nil

        let inputBinding = Binding<String>(
            get: { keyInputs[account] ?? "" },
            set: { keyInputs[account] = $0 }
        )
        let currentTrimmed = (keyInputs[account] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let savedTrimmed = (savedKeys[account] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasUnsavedEdit = !currentTrimmed.isEmpty && (currentTrimmed != savedTrimmed)

        return Section {
            LabeledContent(store.t("当前状态", "Status")) {
                statusBadge(
                    status: status,
                    isVerifying: isVerifying,
                    verification: verification
                )
            }

            if !isValidEndpoint {
                Text(store.t("请填写 HTTPS 地址，不含密钥、查询参数或片段。仅本机可用 HTTP。",
                             "Use HTTPS without credentials, query or fragment. HTTP is allowed only on loopback."))
                    .font(.caption).foregroundStyle(.orange)
            }

            if let variable = status?.environmentVariable, status?.reusedAccount == nil {
                Text(store.t("当前优先使用 \(variable)。「保存」单独验证新钥匙串密钥。「验证」检查正在使用的环境变量密钥。",
                             "\(variable) takes priority. Save checks the new Keychain key. Verify checks the active environment key."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let verification, verification.state != .valid && verification.state != .unconfigured {
                Text(humanVerificationHint(verification))
                    .font(.caption)
                    .foregroundStyle(verification.state == .invalid ? .red : .orange)
            }

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Group {
                        if isRevealed {
                            TextField("", text: inputBinding, prompt: Text(placeholder))
                                .font(.system(.body, design: .monospaced))
                        } else {
                            SecureField("", text: inputBinding, prompt: Text(isBound ? store.t("已保存，输入新密钥可替换", "Saved. Enter a new key to replace it.") : placeholder))
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.leading)

                    if !currentTrimmed.isEmpty || isBound {
                        Button {
                            if isRevealed {
                                revealedAccounts.remove(account)
                            } else {
                                if currentTrimmed.isEmpty && isBound {
                                    let current = store.loadKeychainSecretForSettings(for: account)
                                    keyInputs[account] = current
                                    savedKeys[account] = current
                                }
                                revealedAccounts.insert(account)
                            }
                        } label: {
                            Image(systemName: isRevealed ? "eye.slash" : "eye")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(isRevealed ? store.t("隐藏密钥", "Hide Key") : store.t("显示密钥", "Show Key"))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.55))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                )

                Button(store.t("保存", "Save")) {
                    guard store.saveKeychainSecret(currentTrimmed, for: account) else { return }
                    savedKeys[account] = nil
                    keyInputs[account] = nil
                    revealedAccounts.remove(account)
                }
                .studioPrimaryButton()
                .controlSize(.small)
                .disabled(!isValidEndpoint || !hasUnsavedEdit || isVerifying)

                Button(store.t("验证", "Verify")) {
                    store.verifyCredential(for: account, announceToast: true)
                }
                .studioSecondaryButton()
                .controlSize(.small)
                .disabled(!isConfigured || isVerifying)

                if isBound {
                    Button(store.t("清除", "Clear"), role: .destructive) {
                        store.deleteKeychainSecret(for: account)
                        savedKeys[account] = ""
                        keyInputs[account] = ""
                        revealedAccounts.remove(account)
                    }
                    .studioPrimaryButton()
                    .tint(.red)
                    .controlSize(.small)
                    .disabled(isVerifying)
                } else {
                    Button(store.t("清除", "Clear"), role: .destructive) {
                        store.deleteKeychainSecret(for: account)
                    }
                    .studioSecondaryButton()
                    .controlSize(.small)
                    .disabled(true)
                }
            }
        } header: {
            Text(headerTitle)
        } footer: {
            Text(footerText)
        }
    }

    @ViewBuilder
    private func statusBadge(
        status: CredentialStatus?,
        isVerifying: Bool,
        verification: CredentialVerificationResult?
    ) -> some View {
        let sourceLabel: String = {
            if let reused = status?.reusedAccount {
                return store.t("复用 \(reused.rawValue) 生图密钥", "Reusing \(reused.rawValue) image key")
            }
            if let env = status?.environmentVariable {
                return store.t("环境变量 \(env)", "Env \(env)")
            }
            return store.t("钥匙串", "Keychain")
        }()

        if isVerifying {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(store.t("正在验证...", "Verifying..."))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        } else if status?.configured != true {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text(store.t("未配置", "Not Configured"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let verification {
            switch verification.state {
            case .valid:
                let latency = verification.latencyMs.map { " · \($0) ms" } ?? ""
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(store.t("已获取列表", "List received"))
                        .fontWeight(.semibold)
                    Text("· \(sourceLabel)\(latency)")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .foregroundStyle(.green)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.14), in: Capsule())

            case .rateLimited, .unconfirmed:
                Text(verification.state == .rateLimited
                     ? store.t("限流，暂未验证", "Rate limited · Unverified")
                     : store.t("暂未验证", "Unverified"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)

            case .invalid:
                HStack(spacing: 5) {
                    Image(systemName: "xmark.circle.fill")
                    Text(store.t("未通过验证", "Invalid Key"))
                        .fontWeight(.semibold)
                }
                .font(.caption)
                .foregroundStyle(.red)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Color.red.opacity(0.14), in: Capsule())

            case .networkError:
                HStack(spacing: 5) {
                    Image(systemName: "wifi.exclamationmark")
                    Text(store.t("连接失败", "Network Error"))
                        .fontWeight(.semibold)
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.14), in: Capsule())

            case .unconfigured:
                Text(store.t("未配置", "Not Configured"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 5) {
                Image(systemName: "key.fill")
                Text(store.t("已保存 · \(sourceLabel)", "Saved · \(sourceLabel)"))
            }
            .font(.caption)
            .foregroundStyle(.blue)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Color.blue.opacity(0.12), in: Capsule())
        }
    }

    private func humanVerificationHint(_ result: CredentialVerificationResult) -> String {
        switch result.state {
        case .rateLimited:
            return store.t("服务限流（HTTP 429）。密钥保持不变，请稍后手动验证。",
                           "Rate limited (HTTP 429). Your key is unchanged. Verify again later.")
        case .unconfirmed:
            return store.t("接口未返回可识别的模型列表。请核对地址和模型列表支持情况。",
                           "No recognizable model list. Check the API address and model listing support.")
        case .invalid:
            let code = result.httpStatusCode.map { "（HTTP \($0)）" } ?? ""
            return store.t(
                "接口拒绝了该密钥\(code)，请检查是否复制完整、未过期或已开通权限。",
                "API rejected this key (HTTP \(result.httpStatusCode ?? 0)). Please verify it is complete and active."
            )
        case .networkError:
            return store.t(
                "无法连接接口，请检查本机网络或代理设置后点「验证」重试。",
                "Could not reach the API endpoint. Check your network/proxy and click Verify to retry."
            )
        default:
            return result.message
        }
    }
}
