import DynamicStoryCore
import SwiftUI

/// Native macOS Settings window content (hosted directly inside the `Settings` scene, ⌘,).
/// Uses a top-level `TabView` with no `NavigationStack` so macOS automatically renders
/// authentic toolbar-style preference tabs with SF Symbol icons and unclipped titles.
struct SettingsView: View {
    @Bindable var store: WorkspaceStore

    @State private var geminiKeyInput: String = ""
    @State private var storytellerKeyInput: String = ""
    @State private var openaiKeyInput: String = ""

    var body: some View {
        TabView(selection: $store.selectedSettingsTab) {
            generalTab
                .tabItem {
                    Label(store.t("通用", "General"), systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            keysTab
                .tabItem {
                    Label(store.t("API 密钥", "API Keys"), systemImage: "key.fill")
                }
                .tag(SettingsTab.keys)
        }
        .frame(width: 560, height: store.selectedSettingsTab == .keys ? 510 : 380)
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
        .onAppear {
            store.refreshCredentialStatuses()
        }
    }

    // MARK: - General Tab (Language & Preview Preferences)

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

    // MARK: - API Keys Tab (Local macOS Keychain)

    private var keysTab: some View {
        Form {
            credentialSection(
                account: .gemini,
                input: $geminiKeyInput,
                placeholder: store.t("粘贴你的 Gemini API Key", "Paste your Gemini API Key")
            )

            credentialSection(
                account: .storyteller,
                input: $storytellerKeyInput,
                placeholder: store.t("可选，留空默认复用 Gemini / OpenAI Key", "Optional (falls back to Gemini / OpenAI key)")
            )

            credentialSection(
                account: .openai,
                input: $openaiKeyInput,
                placeholder: store.t("可选，输入 OpenAI API Key", "Optional OpenAI API Key")
            )
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func credentialSection(
        account: CredentialAccount,
        input: Binding<String>,
        placeholder: String
    ) -> some View {
        let status = store.credentialStatuses.first(where: { $0.account == account })
        return Section {
            LabeledContent(store.t("当前状态", "Status")) {
                if let status, status.configured {
                    let src = status.environmentVariable.map {
                        store.t("环境变量 (\($0))", "Env (\($0))")
                    } ?? store.t("macOS 钥匙串", "macOS Keychain")
                    Label(store.t("已配置 · \(src)", "Configured · \(src)"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text(store.t("未配置", "Not Configured"))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                SecureField("", text: input, prompt: Text(placeholder))
                    .studioFormInputField(width: nil)

                Button(store.t("保存", "Save")) {
                    store.saveKeychainSecret(input.wrappedValue, for: account)
                    input.wrappedValue = ""
                }
                .studioPrimaryButton()
                .controlSize(.small)
                .disabled(input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button(store.t("清除", "Clear"), role: .destructive) {
                    store.deleteKeychainSecret(for: account)
                }
                .studioSecondaryButton()
                .controlSize(.small)
                .disabled(status?.source != .keychain)
            }
        } header: {
            Text(store.credentialDisplayName(account))
        } footer: {
            if account == .gemini {
                Text(store.t(
                    "密钥仅保存在你本机 macOS 钥匙串并与 dsw CLI 共享，绝不写入配方或上传。",
                    "Stored locally in your macOS Login Keychain and shared with the dsw CLI. Never written to recipes."
                ))
            }
        }
    }
}
