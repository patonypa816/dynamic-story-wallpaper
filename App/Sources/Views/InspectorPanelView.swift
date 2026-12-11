import DynamicStoryCore
import SwiftUI

/// Right-hand native macOS `.inspector` with two human-friendly tabs:
/// "This Frame" (edit active moment) and "Wallpaper" (edit overall style, mode, solar/24h driver).
struct InspectorPanelView: View {
    @Bindable var store: WorkspaceStore
    let activeFrame: KeyframeSpec?

    @State private var ideaPrompt: String = ""
    @State private var draftFrameCount: Int = 8
    @State private var newLockedElement: String = ""
    @State private var showAdvancedModel: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $store.inspectorTab) {
                ForEach(InspectorTab.allCases) { tab in
                    Text(tab.title(in: store.appLanguage)).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            switch store.inspectorTab {
            case .frame:
                frameInspectorForm
            case .project:
                projectInspectorForm
            }
        }
    }

    // MARK: - Tab 1: This Frame

    @ViewBuilder
    private var frameInspectorForm: some View {
        if let recipe = store.recipe,
           let frame = activeFrame,
           let frameIdx = recipe.keyframes.firstIndex(where: { $0.id == frame.id }) {
            let driver = recipe.schedule.effectiveDriver

            Form {
                Section {
                    if driver == .solar {
                        Picker(store.t("太阳阶段", "Sun Stage"), selection: Binding(
                            get: { store.recipe?.keyframes[frameIdx].effectiveSolarPhase ?? .noon },
                            set: { newPhase in
                                store.recipe?.keyframes[frameIdx].solarPhase = newPhase
                                store.recipe?.keyframes[frameIdx].time = newPhase.defaultTime
                                store.currentMinute = Double(newPhase.defaultTime.minutesSinceMidnight)
                                store.markRecipeDirty()
                            }
                        )) {
                            ForEach(SolarPhase.allCases, id: \.self) { phase in
                                Label(store.solarPhaseLabel(phase), systemImage: store.solarPhaseIcon(phase))
                                    .tag(phase)
                            }
                        }
                    } else {
                        TimeOfDayPicker(
                            title: store.t("出现时间", "Time"),
                            time: Binding(
                                get: { store.recipe?.keyframes[frameIdx].time ?? (try! TimeOfDay(hour: 12, minute: 0)) },
                                set: { newTime in
                                    store.recipe?.keyframes[frameIdx].time = newTime
                                    store.currentMinute = Double(newTime.minutesSinceMidnight)
                                    store.markRecipeDirty()
                                }
                            )
                        )
                    }

                    if let dims = store.frameDimensions[frame.id] {
                        LabeledContent(store.t("当前分辨率", "Resolution")) {
                            Text("\(String(dims.width)) × \(String(dims.height))")
                                .font(.system(.callout, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.t("光线与氛围", "Lighting & Mood"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.keyframes[frameIdx].light ?? "" },
                                set: {
                                    store.recipe?.keyframes[frameIdx].light = $0
                                    store.markRecipeDirty()
                                }
                            ),
                            prompt: Text(store.t("例如：清晨暖阳斜射进来...", "e.g. Warm golden sunrise light...")),
                            axis: .vertical
                        )
                        .lineLimit(2...4)
                        .studioFormInputField(width: nil)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.t("画面内容", "What Happens Here"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.keyframes[frameIdx].action ?? "" },
                                set: {
                                    store.recipe?.keyframes[frameIdx].action = $0
                                    store.markRecipeDirty()
                                }
                            ),
                            prompt: Text(store.t("描述这一刻的主体与变化...", "Describe the scene or character action...")),
                            axis: .vertical
                        )
                        .lineLimit(2...5)
                        .studioFormInputField(width: nil)
                    }
                } header: {
                    Text(store.t("这一幕的设定", "Moment Details"))
                }

                Section {
                    if let qa = store.qaReport?.frames.first(where: { $0.frameID == frame.id }) {
                        LabeledContent(store.t("对齐状态", "Alignment")) {
                            Text(store.qaStatusLabel(qa.status))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(statusColor(qa.status).opacity(0.18), in: Capsule())
                                .foregroundStyle(statusColor(qa.status))
                        }
                        Text(store.humanQASummary(qa))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker(store.t("保持一致的方式", "Consistency"), selection: Binding(
                        get: { store.recipe?.keyframes[frameIdx].reference ?? .anchor },
                        set: {
                            store.recipe?.keyframes[frameIdx].reference = $0
                            store.markRecipeDirty()
                        }
                    )) {
                        Text(store.t("始终参照第一张底图", "Always match first image")).tag(ReferenceStrategy.anchor)
                        Text(store.t("连贯参照上一张画面", "Follow previous moment")).tag(ReferenceStrategy.anchorAndPrevious)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.t("专属画面描述（可选）", "Custom Prompt Override"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.keyframes[frameIdx].promptOverride ?? "" },
                                set: {
                                    store.recipe?.keyframes[frameIdx].promptOverride = $0.isEmpty ? nil : $0
                                    store.markRecipeDirty()
                                }
                            ),
                            prompt: Text(store.t("留空则自动沿用整体画风...", "Leave empty to use overall style...")),
                            axis: .vertical
                        )
                        .lineLimit(2...5)
                        .studioFormInputField(width: nil)
                    }

                    HStack(spacing: 8) {
                        Button(store.t("重画这一张", "Redraw")) {
                            store.generateFrames(targetFrameID: frame.id)
                        }
                        .studioPrimaryButton()
                        .controlSize(.small)
                        .disabled(store.isBusy)

                        Button(store.t("换成本地照片...", "Import Photo...")) {
                            store.importFrameImage(for: frame.id)
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                    }
                } header: {
                    Text(store.t("生成与微调", "Generate & Refine"))
                }

                Section {
                    let versions = store.historyByFrame[frame.id] ?? []
                    if versions.isEmpty {
                        Text(store.t(
                            "暂无历史版本。每次重画或替换照片，旧图都会自动保存在这里，随时可以撤销回退。",
                            "No previous versions yet. Every redraw or replacement is automatically backed up here."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        ForEach(versions) { version in
                            HStack(spacing: 8) {
                                if let thumb = store.historyThumbnails[version.url] {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                                        .frame(width: 58, height: 33)
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(.quaternary)
                                        .frame(width: 58, height: 33)
                                }
                                Text(version.filename)
                                    .font(.system(.caption2, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                Button(store.t("恢复", "Restore")) {
                                    store.restoreHistoryVersion(version, for: frame.id)
                                }
                                .studioSecondaryButton()
                                .controlSize(.mini)
                            }
                        }
                    }
                } header: {
                    Text(store.t("历史版本", "History"))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: - Tab 2: Wallpaper (Whole Project Settings)

    @ViewBuilder
    private var projectInspectorForm: some View {
        if let recipe = store.recipe {
            Form {
                Section {
                    LabeledContent(store.t("名称", "Title")) {
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.title ?? "" },
                                set: {
                                    store.recipe?.title = $0
                                    store.markRecipeDirty()
                                }
                            ),
                            prompt: Text(store.t("给这套壁纸起个名字", "Wallpaper title"))
                        )
                        .studioFormInputField(width: 190)
                    }

                    Picker(store.t("变化方式", "Style"), selection: Binding(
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
                            store.markRecipeDirty()
                        }
                    )) {
                        Text(store.t("光影渐变", "Lighting")).tag(WallpaperMode.lighting)
                        Text(store.t("定时翻页", "Story")).tag(WallpaperMode.comic)
                    }
                    .pickerStyle(.segmented)

                    Picker(store.t("切换依据", "Trigger"), selection: Binding(
                        get: { store.recipe?.schedule.effectiveDriver ?? .time },
                        set: { newDriver in
                            store.recipe?.schedule.driver = newDriver
                            store.markRecipeDirty()
                        }
                    )) {
                        Text(store.t("按 24 小时", "24h Clock")).tag(ScheduleDriver.time)
                        Text(store.t("随日出日落", "Solar")).tag(ScheduleDriver.solar)
                    }
                    .pickerStyle(.segmented)

                    if recipe.mode == .lighting {
                        LabeledContent(store.t("过渡细腻度", "Smoothness")) {
                            Picker("", selection: Binding(
                                get: { store.recipe?.schedule.targetFrameCount ?? 24 },
                                set: {
                                    store.recipe?.schedule.targetFrameCount = $0
                                    store.markRecipeDirty()
                                }
                            )) {
                                Text(store.t("12 帧", "12")).tag(12)
                                Text(store.t("24 帧", "24")).tag(24)
                                Text(store.t("48 帧", "48")).tag(48)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                        }
                    }
                } header: {
                    Text(store.t("壁纸模式", "Wallpaper Mode"))
                } footer: {
                    Text(recipe.schedule.effectiveDriver == .solar
                         ? store.t("随日出日落：系统将根据你所在城市一年四季的真实天色自动切换，无需后台常驻。", "Solar mode follows your local city's real sunrise and sunset all year with zero battery drain.")
                         : store.t("按 24 小时：严格按照你设定的时间表切换画面，适合有明确作息节奏的故事壁纸。", "24-hour clock switches strictly on your chosen timetable."))
                }

                Section {
                    if recipe.schedule.effectiveDriver == .time {
                        TimeOfDayPicker(
                            title: store.t("进入夜晚", "Night Starts"),
                            time: Binding(
                                get: { store.recipe?.schedule.nightRange.start ?? (try! TimeOfDay(hour: 20, minute: 0)) },
                                set: {
                                    store.recipe?.schedule.nightRange.start = $0
                                    store.markRecipeDirty()
                                }
                            )
                        )
                        TimeOfDayPicker(
                            title: store.t("进入白天", "Day Starts"),
                            time: Binding(
                                get: { store.recipe?.schedule.nightRange.end ?? (try! TimeOfDay(hour: 8, minute: 0)) },
                                set: {
                                    store.recipe?.schedule.nightRange.end = $0
                                    store.markRecipeDirty()
                                }
                            )
                        )
                    }
                    TimeOfDayPicker(
                        title: store.t("浅色静态图", "Light Cover"),
                        time: Binding(
                            get: { store.recipe?.schedule.lightAppearanceFrame ?? (try! TimeOfDay(hour: 13, minute: 30)) },
                            set: {
                                store.recipe?.schedule.lightAppearanceFrame = $0
                                store.markRecipeDirty()
                            }
                        )
                    )
                    TimeOfDayPicker(
                        title: store.t("深色静态图", "Dark Cover"),
                        time: Binding(
                            get: { store.recipe?.schedule.darkAppearanceFrame ?? (try! TimeOfDay(hour: 20, minute: 0)) },
                            set: {
                                store.recipe?.schedule.darkAppearanceFrame = $0
                                store.markRecipeDirty()
                            }
                        )
                    )
                } header: {
                    Text(store.t("时间与静态封面", "Schedule & Covers"))
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.t("整体画风", "Art Style"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.styleBible.artStyle ?? "" },
                                set: {
                                    store.recipe?.styleBible.artStyle = $0
                                    store.markRecipeDirty()
                                }
                            ),
                            prompt: Text(store.t("例如：温暖日系水彩插画...", "Describe the unified art style...")),
                            axis: .vertical
                        )
                        .lineLimit(2...4)
                        .studioFormInputField(width: nil)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.t("全天固定不变的内容", "Always Keep Unchanged"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(Array(recipe.styleBible.lockedElements.enumerated()), id: \.offset) { idx, elem in
                            HStack(spacing: 6) {
                                Text(elem)
                                    .font(.caption)
                                Spacer()
                                Button(role: .destructive) {
                                    store.recipe?.styleBible.lockedElements.remove(at: idx)
                                    store.markRecipeDirty()
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        HStack(spacing: 6) {
                            TextField(
                                "",
                                text: $newLockedElement,
                                prompt: Text(store.t("例如：窗框位置不变...", "e.g. Same window frame..."))
                            )
                            .studioFormInputField(width: nil)
                            Button(store.t("添加", "Add")) {
                                let trimmed = newLockedElement.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                store.recipe?.styleBible.lockedElements.append(trimmed)
                                newLockedElement = ""
                                store.markRecipeDirty()
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                        }
                    }

                    LabeledContent(store.t("用自己的照片起步", "Own Photo Anchor")) {
                        Button(recipe.references?.anchorImage == nil ? store.t("导入照片...", "Import...") : store.t("更换照片...", "Change...")) {
                            store.importReference(role: .anchor)
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                    }
                } header: {
                    Text(store.t("画风与参考图", "Style & Reference"))
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField(
                            "",
                            text: $ideaPrompt,
                            prompt: Text(store.t("说一个想法，让 AI 帮你写出整套分镜...", "Describe an idea to draft the whole storyboard...")),
                            axis: .vertical
                        )
                        .lineLimit(2...4)
                        .studioFormInputField(width: nil)

                        HStack {
                            Stepper(store.t("\(draftFrameCount) 幕", "\(draftFrameCount) scenes"), value: $draftFrameCount, in: 2...24)
                                .monospacedDigit()
                            Spacer()
                            Button(store.t("AI 帮我想分镜", "Draft Scenes")) {
                                store.runStoryboardGeneration(idea: ideaPrompt, frameCount: draftFrameCount)
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                            .disabled(ideaPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isBusy)
                        }
                    }
                } header: {
                    Text(store.t("AI 灵感助手", "AI Storyboard Helper"))
                }

                Section {
                    DisclosureGroup(store.t("模型与分辨率偏好（高级）", "Model & Resolution (Advanced)"), isExpanded: $showAdvancedModel) {
                        LabeledContent(store.t("生图模型", "Model")) {
                            TextField(
                                "",
                                text: Binding(
                                    get: { store.recipe?.providers?.imageProvider.model ?? GeminiImageProvider.defaultModel },
                                    set: { value in
                                        if store.recipe?.providers == nil { store.recipe?.providers = ProviderSettings() }
                                        store.recipe?.providers?.imageProvider.model = value
                                        store.markRecipeDirty()
                                    }
                                ),
                                prompt: Text(GeminiImageProvider.defaultModel)
                            )
                            .studioFormInputField(width: 170)
                        }

                        Picker(store.t("画质档位", "Quality"), selection: Binding(
                            get: { store.recipe?.canvas.imageSize ?? .k2 },
                            set: {
                                store.recipe?.canvas.imageSize = $0
                                store.markRecipeDirty()
                            }
                        )) {
                            ForEach(ImageSizePreset.allCases, id: \.self) { size in
                                Text(size.rawValue).tag(size)
                            }
                        }
                        .pickerStyle(.segmented)

                        Picker(store.t("接口兼容", "API Style"), selection: Binding(
                            get: { store.recipe?.providers?.imageProvider.apiStyle ?? .interactions },
                            set: { style in
                                if store.recipe?.providers == nil { store.recipe?.providers = ProviderSettings() }
                                store.recipe?.providers?.imageProvider.apiStyle = style
                                store.markRecipeDirty()
                            }
                        )) {
                            Text(store.t("官方默认接口", "Official Interactions")).tag(GeminiAPIStyle.interactions)
                            Text(store.t("代理兼容模式", "Proxy Compatible")).tag(GeminiAPIStyle.generateContent)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    private func statusColor(_ status: QAStatus) -> Color {
        switch status {
        case .passed: return .green
        case .autoAligned, .needsAutoAlign: return .orange
        case .rejected, .missing: return .red
        }
    }
}
