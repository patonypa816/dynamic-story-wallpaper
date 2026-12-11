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
                    Text("BYOK API Keys (macOS Login Keychain)")
                        .font(.title3.bold())
                    Text("Keys are stored locally in your macOS Keychain and shared with `dsw` CLI. Never committed or written to project.json.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            Form {
                credentialSection(
                    account: .gemini,
                    input: $geminiKeyInput,
                    placeholder: "Enter Gemini API Key (x-goog-api-key)"
                )

                credentialSection(
                    account: .storyteller,
                    input: $storytellerKeyInput,
                    placeholder: "Enter Storyteller LLM Key (optional; falls back to GEMINI_API_KEY / OPENAI_API_KEY)"
                )

                credentialSection(
                    account: .openai,
                    input: $openaiKeyInput,
                    placeholder: "Enter OpenAI API Key (optional)"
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
        return Section(account.displayName) {
            LabeledContent("Status") {
                if let status, status.configured {
                    let src = status.environmentVariable.map { "Environment (\($0))" } ?? "macOS Keychain"
                    Text("Configured via \(src)")
                        .foregroundStyle(.green)
                } else {
                    Text("Not Configured")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                SecureField(placeholder, text: input)
                Button("Save") {
                    store.saveKeychainSecret(input.wrappedValue, for: account)
                    input.wrappedValue = ""
                }
                .disabled(input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Clear", role: .destructive) {
                    store.deleteKeychainSecret(for: account)
                }
                .disabled(status?.source != .keychain)
            }
        }
    }
}
