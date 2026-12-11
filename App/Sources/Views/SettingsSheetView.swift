import DynamicStoryCore
import SwiftUI

struct SettingsSheetView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var geminiKeyInput: String = ""
    @State private var storytellerKeyInput: String = ""
    @State private var openaiKeyInput: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.t("界面语言与 BYOK 密钥设置", "Language & BYOK API Keys"))
                        .font(.title3.bold())
                    Text(store.t(
                        "所有密钥仅保存在你本机 macOS 钥匙串并与 `dsw` CLI 共享，绝不写入 project.json 或上传。",
                        "Keys are stored locally in your macOS Keychain and shared with `dsw` CLI. Never committed or written to project.json."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(store.t("完成", "Done")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            Form {
                Section(store.t("界面语言（实时生效，无需重启）", "Interface Language (Instant Switch)")) {
                    Picker(store.t("显示语言", "Language"), selection: $store.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayTitle(in: store.appLanguage)).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                credentialSection(
                    account: .gemini,
                    input: $geminiKeyInput,
                    placeholder: store.t("输入你的 Gemini API Key（x-goog-api-key）", "Enter Gemini API Key (x-goog-api-key)")
                )

                credentialSection(
                    account: .storyteller,
                    input: $storytellerKeyInput,
                    placeholder: store.t("输入编剧大模型 Key（可选，留空自动复用 GEMINI_API_KEY / OPENAI_API_KEY）", "Enter Storyteller LLM Key (optional; falls back to GEMINI_API_KEY / OPENAI_API_KEY)")
                )

                credentialSection(
                    account: .openai,
                    input: $openaiKeyInput,
                    placeholder: store.t("输入 OpenAI API Key（可选）", "Enter OpenAI API Key (optional)")
                )
            }
            .formStyle(.grouped)
        }
        .onAppear {
            store.refreshCredentialStatuses()
        }
    }

    private func credentialSection(
        account: CredentialAccount,
        input: Binding<String>,
        placeholder: String
    ) -> some View {
        let status = store.credentialStatuses.first(where: { $0.account == account })
        return Section(store.credentialDisplayName(account)) {
            LabeledContent(store.t("当前状态", "Status")) {
                if let status, status.configured {
                    let src = status.environmentVariable.map {
                        store.t("环境变量（\($0)）", "Environment (\($0))")
                    } ?? store.t("本机 macOS 钥匙串", "macOS Keychain")
                    Text(store.t("已配置（来源：\(src)）", "Configured via \(src)"))
                        .foregroundStyle(.green)
                } else {
                    Text(store.t("未配置", "Not Configured"))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                SecureField(placeholder, text: input)
                Button(store.t("保存", "Save")) {
                    store.saveKeychainSecret(input.wrappedValue, for: account)
                    input.wrappedValue = ""
                }
                .disabled(input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button(store.t("清除", "Clear"), role: .destructive) {
                    store.deleteKeychainSecret(for: account)
                }
                .disabled(status?.source != .keychain)
            }
        }
    }
}
