import AppKit
import DynamicStoryCore
import SwiftUI

struct ProjectSetupView: View {
    @Bindable var store: WorkspaceStore
    @State private var nightStartText: String = "20:00"
    @State private var nightEndText: String = "08:00"
    @State private var lightTimeText: String = "13:30"
    @State private var darkTimeText: String = "20:00"
    @State private var copiedCLIHint: Bool = false

    var body: some View {
        if let recipe = store.recipe {
            Form {
                Section(store.t("项目基础设置", "Project Basics")) {
                    TextField(store.t("项目名称", "Project Title"), text: binding(\.title))
                    Picker(store.t("渲染管线模式", "Pipeline Mode"), selection: Binding(
                        get: { store.recipe?.mode ?? .lighting },
                        set: { newMode in
                            guard var r = store.recipe else { return }
                            r.mode = newMode
                            if newMode == .comic {
                                r.schedule.targetFrameCount = r.keyframes.count
                            } else if r.schedule.targetFrameCount < r.keyframes.count {
                                r.schedule.targetFrameCount = max(24, r.keyframes.count)
                            }
                            store.recipe = r
                        }
                    )) {
                        Text(store.t("光影线（Linear RGB 线性光补帧）", "Lighting Mode (Linear RGB Interpolation)")).tag(WallpaperMode.lighting)
                        Text(store.t("漫画线（独立分镜切幕，零混叠）", "Comic Mode (Independent Panels, No Blending)")).tag(WallpaperMode.comic)
                    }
                    .pickerStyle(.segmented)

                    if recipe.mode == .lighting {
                        Stepper(
                            store.t("目标 HEIC 总帧数：\(recipe.schedule.targetFrameCount)", "Target HEIC Frame Count: \(recipe.schedule.targetFrameCount)"),
                            value: Binding(
                                get: { store.recipe?.schedule.targetFrameCount ?? 24 },
                                set: { store.recipe?.schedule.targetFrameCount = $0 }
                            ),
                            in: max(2, recipe.keyframes.count)...96
                        )
                    } else {
                        LabeledContent(store.t("目标 HEIC 总帧数", "Target HEIC Frame Count")) {
                            Text(store.t(
                                "\(recipe.keyframes.count)（漫画线严格锁定与关键帧数一致）",
                                "\(recipe.keyframes.count) (locked to keyframe count in comic mode)"
                            ))
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                Section(store.t("24 小时作息与浅/深色外观映射", "24-Hour Schedule & Appearance Mapping")) {
                    HStack {
                        TextField(store.t("入夜时间 (HH:MM)", "Night Start (HH:MM)"), text: $nightStartText)
                        TextField(store.t("日出时间 (HH:MM)", "Night End (HH:MM)"), text: $nightEndText)
                    }
                    HStack {
                        TextField(store.t("浅色外观帧时间 (HH:MM)", "Light Appearance (HH:MM)"), text: $lightTimeText)
                        TextField(store.t("深色外观帧时间 (HH:MM)", "Dark Appearance (HH:MM)"), text: $darkTimeText)
                    }
                    Button(store.t("应用作息时间", "Apply Schedule Times")) {
                        applyScheduleTimes()
                    }
                }

                Section(store.t("自有原图参考（可选：用自己的照片或角色卡起步）", "User Reference Assets (Optional Own Photo / Character Sheet)")) {
                    LabeledContent(store.t("自有母图（Anchor）", "Anchor Photo / Artwork")) {
                        HStack {
                            Text(recipe.references?.anchorImage ?? store.t("未导入（由 AI 从零生成）", "None (AI generates from scratch)"))
                                .foregroundStyle(.secondary)
                            Button(store.t("导入母图...", "Import Anchor...")) {
                                store.importReference(role: .anchor)
                            }
                        }
                    }

                    LabeledContent(store.t("角色 / 风格设定卡", "Character / Style Sheets")) {
                        HStack {
                            let count = recipe.references?.characterSheets.count ?? 0
                            Text(count == 0
                                 ? store.t("未导入", "None")
                                 : store.t("已导入 \(count) 张", "\(count) file(s)"))
                                .foregroundStyle(.secondary)
                            Button(store.t("添加参考图...", "Add Reference...")) {
                                store.importReference(role: .characterSheet)
                            }
                        }
                    }
                }

                Section(store.t("Gemini 画师模型偏好（API Key 保存在本机钥匙串，不写入配方）", "Gemini Image Model Preferences (BYOK Key stored in Keychain)")) {
                    TextField(store.t("模型 ID", "Model ID"), text: Binding(
                        get: { store.recipe?.providers?.imageProvider.model ?? GeminiImageProvider.defaultModel },
                        set: { value in
                            ensureProviders()
                            store.recipe?.providers?.imageProvider.model = value
                        }
                    ))

                    Picker(store.t("接口协议风格", "API Style"), selection: Binding(
                        get: { store.recipe?.providers?.imageProvider.apiStyle ?? .interactions },
                        set: { style in
                            ensureProviders()
                            store.recipe?.providers?.imageProvider.apiStyle = style
                        }
                    )) {
                        Text(store.t("官方 Interactions API（/v1beta/interactions）", "Official Interactions API (/v1beta/interactions)")).tag(GeminiAPIStyle.interactions)
                        Text(store.t("经典 generateContent（兼容中转反代）", "Classic generateContent (Proxy compatible)")).tag(GeminiAPIStyle.generateContent)
                    }

                    Picker(store.t("出图分辨率档位", "Resolution Tier"), selection: Binding(
                        get: { store.recipe?.canvas.imageSize ?? .k2 },
                        set: { store.recipe?.canvas.imageSize = $0 }
                    )) {
                        ForEach(ImageSizePreset.allCases, id: \.self) { size in
                            Text(size.rawValue).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section(store.t("AI Agent 与 `dsw` CLI 协作集成", "Agent & CLI Integration (`dsw`)")) {
                    Text(store.t(
                        "外部 AI Agent 与 `dsw` 命令行工具共用完全相同的项目文件夹与 macOS 钥匙串凭据，支持 Agent 生成后直接回到本审片台微调。",
                        "External AI agents and the `dsw` CLI operate on the exact same project folder and share macOS Login Keychain credentials."
                    ))
                    .font(.callout)
                    .foregroundStyle(.secondary)

                    HStack {
                        Text("swift build -c release && cp .build/release/dsw /usr/local/bin/dsw")
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button(copiedCLIHint ? store.t("已复制", "Copied") : store.t("复制 CLI 安装命令", "Copy Install Command")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(
                                "swift build -c release && cp .build/release/dsw /usr/local/bin/dsw",
                                forType: .string
                            )
                            copiedCLIHint = true
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .onAppear { syncTimeFields() }
            .onChange(of: store.workspace?.rootURL) { _, _ in syncTimeFields() }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<Recipe, T>) -> Binding<T> {
        Binding(
            get: { store.recipe![keyPath: keyPath] },
            set: { store.recipe?[keyPath: keyPath] = $0 }
        )
    }

    private func ensureProviders() {
        if store.recipe?.providers == nil {
            store.recipe?.providers = ProviderSettings()
        }
    }

    private func syncTimeFields() {
        guard let sched = store.recipe?.schedule else { return }
        nightStartText = sched.nightRange.start.formatted
        nightEndText = sched.nightRange.end.formatted
        lightTimeText = sched.lightAppearanceFrame.formatted
        darkTimeText = sched.darkAppearanceFrame.formatted
    }

    private func applyScheduleTimes() {
        do {
            let ns = try TimeOfDay(parsing: nightStartText)
            let ne = try TimeOfDay(parsing: nightEndText)
            let lf = try TimeOfDay(parsing: lightTimeText)
            let df = try TimeOfDay(parsing: darkTimeText)
            store.recipe?.schedule.nightRange = TimeRange(start: ns, end: ne)
            store.recipe?.schedule.lightAppearanceFrame = lf
            store.recipe?.schedule.darkAppearanceFrame = df
            store.saveCurrentRecipe()
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}
