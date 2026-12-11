import DynamicStoryCore
import SwiftUI

struct SettingsSheetView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var geminiKeyInput: String = ""
    @State private var storytellerKeyInput: String = ""
    @State private var openaiKeyInput: String = ""

    var body: some View {
        NavigationStack {
            TabView {
                keysTab
                    .tabItem {
                        Label(store.t("API 密钥", "API Keys"), systemImage: "key.fill")
                    }

                generalTab
                    .tabItem {
                        Label(store.t("通用与语言", "General"), systemImage: "gearshape")
                    }
            }
            .padding(.top, 8)
            .navigationTitle(store.t("偏好设置", "Settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.t("完成", "Done")) {
                        dismiss()
                    }
                    .studioPrimaryButton()
                    .controlSize(.small)
                }
            }
        }
        .onAppear {
            store.refreshCredentialStatuses()
        }
    }

    private var generalTab: some View {
        Form {
            Section {
                Picker(store.t("界面语言", "Language"), selection: $store.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayTitle(in: store.appLanguage)).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text(store.t("语言", "Language"))
            } footer: {
                Text(store.t("切换语言后全窗口实时生效，无需重启应用。", "Language updates immediately across the app without restarting."))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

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
            LabeledContent(store.t("状态", "Status")) {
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
                Text(store.t("密钥仅保存在你本机 macOS 钥匙串并与 dsw CLI 共享，绝不写入配方或上传。", "Stored locally in your macOS Login Keychain and shared with the dsw CLI. Never written to recipes."))
            }
        }
    }
}
