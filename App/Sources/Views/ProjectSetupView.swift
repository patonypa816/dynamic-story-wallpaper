import AppKit
import DynamicStoryCore
import SwiftUI

struct ProjectSetupView: View {
    @Bindable var store: WorkspaceStore
    @State private var copiedCLIHint: Bool = false

    var body: some View {
        if let recipe = store.recipe {
            Form {
                Section {
                    LabeledContent(store.t("项目名称", "Project Title")) {
                        TextField(
                            "",
                            text: binding(\.title),
                            prompt: Text(store.t("输入壁纸项目名称", "Wallpaper title"))
                        )
                        .studioFormInputField(width: 300)
                    }

                    Picker(store.t("渲染管线", "Pipeline"), selection: Binding(
                        get: { store.recipe?.mode ?? .lighting },
                        set: { newMode in
                            guard var r = store.recipe else { return }
                            r.mode = newMode
                            if newMode == .comic {
                                r.schedule.targetFrameCount = r.keyframes.count
                            } else if r.schedule.targetFrameCount <= r.keyframes.count {
                                r.schedule.targetFrameCount = max(24, r.keyframes.count)
                            }
                            store.recipe = r
                        }
                    )) {
                        Text(store.t("光影线", "Lighting")).tag(WallpaperMode.lighting)
                        Text(store.t("漫画线", "Comic")).tag(WallpaperMode.comic)
                    }
                    .pickerStyle(.segmented)

                    if recipe.mode == .lighting {
                        LabeledContent(store.t("导出总帧数", "Target Frames")) {
                            HStack(spacing: 12) {
                                Picker("", selection: Binding(
                                    get: { store.recipe?.schedule.targetFrameCount ?? 24 },
                                    set: { store.recipe?.schedule.targetFrameCount = $0 }
                                )) {
                                    Text("12").tag(12)
                                    Text("24").tag(24)
                                    Text("48").tag(48)
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .frame(width: 156)

                                Stepper(
                                    "\(recipe.schedule.targetFrameCount)",
                                    value: Binding(
                                        get: { store.recipe?.schedule.targetFrameCount ?? 24 },
                                        set: { store.recipe?.schedule.targetFrameCount = $0 }
                                    ),
                                    in: max(2, recipe.keyframes.count)...96
                                )
                                .monospacedDigit()
                            }
                        }
                    } else {
                        LabeledContent(store.t("导出总帧数", "Target Frames")) {
                            Text(store.t("\(recipe.keyframes.count) 帧（与分镜数锁定一致）", "\(recipe.keyframes.count) frames (locked to panels)"))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(store.t("基本配置", "General"))
                } footer: {
                    Text(recipe.mode == .lighting
                         ? store.t("光影线：使用少量对齐关键帧 + Linear RGB 线性光平滑补帧，夜间平台期自动复用纯夜帧以节省体积。", "Lighting mode interpolates between aligned keyframes in Linear RGB and reuses a single night plateau frame.")
                         : store.t("漫画线：按时间表独立切幕，严格禁止像素线性混合，杜绝移动角色重影。", "Comic mode switches independent story panels directly with zero pixel blending."))
                }

                Section {
                    TimeOfDayPicker(
                        title: store.t("入夜时间", "Night Starts"),
                        time: Binding(
                            get: { store.recipe?.schedule.nightRange.start ?? (try! TimeOfDay(hour: 20, minute: 0)) },
                            set: { store.recipe?.schedule.nightRange.start = $0 }
                        )
                    )
                    TimeOfDayPicker(
                        title: store.t("日出时间", "Night Ends"),
                        time: Binding(
                            get: { store.recipe?.schedule.nightRange.end ?? (try! TimeOfDay(hour: 8, minute: 0)) },
                            set: { store.recipe?.schedule.nightRange.end = $0 }
                        )
                    )
                    TimeOfDayPicker(
                        title: store.t("浅色外观帧", "Light Appearance"),
                        time: Binding(
                            get: { store.recipe?.schedule.lightAppearanceFrame ?? (try! TimeOfDay(hour: 13, minute: 30)) },
                            set: { store.recipe?.schedule.lightAppearanceFrame = $0 }
                        )
                    )
                    TimeOfDayPicker(
                        title: store.t("深色外观帧", "Dark Appearance"),
                        time: Binding(
                            get: { store.recipe?.schedule.darkAppearanceFrame ?? (try! TimeOfDay(hour: 20, minute: 0)) },
                            set: { store.recipe?.schedule.darkAppearanceFrame = $0 }
                        )
                    )
                } header: {
                    Text(store.t("24 小时作息", "24-Hour Schedule"))
                } footer: {
                    Text(store.t("修改时间后立即生效，按 ⌘S 保存到 project.json。浅/深色外观帧用于 macOS 静态外观与访达封面。", "Changes take effect immediately (⌘S to save). Light/Dark frames map to macOS static appearance and cover thumbnails."))
                }

                Section {
                    LabeledContent(store.t("自有母图", "Anchor Photo")) {
                        HStack(spacing: 10) {
                            Text(recipe.references?.anchorImage ?? store.t("未导入", "None"))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Button(store.t("选择图片...", "Choose...")) {
                                store.importReference(role: .anchor)
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                        }
                    }

                    LabeledContent(store.t("角色与风格卡", "Character Sheets")) {
                        HStack(spacing: 10) {
                            let count = recipe.references?.characterSheets.count ?? 0
                            Text(count == 0 ? store.t("未导入", "None") : store.t("已导入 \(count) 张", "\(count) file(s)"))
                                .foregroundStyle(.secondary)
                            Button(store.t("添加参考...", "Add...")) {
                                store.importReference(role: .characterSheet)
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                        }
                    }
                } header: {
                    Text(store.t("自有参考素材", "Reference Assets"))
                } footer: {
                    Text(store.t("可选导入你自己的照片或画作作为母图起步，文件将自动复制到项目的 references 目录中。", "Optionally start from your own photo or character sheet. Files are copied into the project's references folder."))
                }

                Section {
                    LabeledContent(store.t("生图模型", "Model ID")) {
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.providers?.imageProvider.model ?? GeminiImageProvider.defaultModel },
                                set: { value in
                                    ensureProviders()
                                    store.recipe?.providers?.imageProvider.model = value
                                }
                            ),
                            prompt: Text(GeminiImageProvider.defaultModel)
                        )
                        .studioFormInputField(width: 300)
                    }

                    Picker(store.t("接口协议", "API Style"), selection: Binding(
                        get: { store.recipe?.providers?.imageProvider.apiStyle ?? .interactions },
                        set: { style in
                            ensureProviders()
                            store.recipe?.providers?.imageProvider.apiStyle = style
                        }
                    )) {
                        Text(store.t("官方 Interactions API", "Official Interactions API")).tag(GeminiAPIStyle.interactions)
                        Text(store.t("经典 generateContent（兼容代理）", "Classic generateContent (Proxy)")).tag(GeminiAPIStyle.generateContent)
                    }

                    Picker(store.t("输出分辨率", "Resolution"), selection: Binding(
                        get: { store.recipe?.canvas.imageSize ?? .k2 },
                        set: { store.recipe?.canvas.imageSize = $0 }
                    )) {
                        ForEach(ImageSizePreset.allCases, id: \.self) { size in
                            Text(size.rawValue).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(store.t("Gemini 模型偏好", "Gemini Model"))
                } footer: {
                    Text(store.t("此处仅保存非敏感模型偏好；你的 API Key 单独保存在本机 macOS 钥匙串中，绝不会写入配方文件。", "Only non-secret model preferences are stored here. API keys live exclusively in macOS Login Keychain."))
                }

                Section {
                    LabeledContent(store.t("安装命令行工具", "Install dsw CLI")) {
                        Button(copiedCLIHint ? store.t("已复制命令", "Copied") : store.t("复制构建安装命令", "Copy Build Command")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(
                                "swift build -c release && cp .build/release/dsw /usr/local/bin/dsw",
                                forType: .string
                            )
                            copiedCLIHint = true
                            store.showToast(store.t("已复制 dsw CLI 安装命令", "Copied dsw CLI install command"))
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                    }
                } header: {
                    Text(store.t("AI Agent 与命令行协作", "Agent & CLI Integration"))
                } footer: {
                    Text(store.t("外部 AI Agent 与 dsw 命令行直接操作同一项目目录并共享钥匙串，支持 Agent 生成后回到本应用精细审片。", "External AI agents and the dsw CLI share this exact folder and Keychain for seamless human-agent handoff."))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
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
}
