import DynamicStoryCore
import SwiftUI

/// Right-hand native macOS `.inspector` with two human-friendly tabs:
/// "This Frame" (edit active moment) and "Wallpaper" (edit overall style, mode, solar/24h driver).
struct InspectorPanelView: View {
    @Bindable var store: WorkspaceStore
    let activeFrame: KeyframeSpec?
    @Environment(\.openSettings) private var openSettings

    @State private var ideaPrompt: String = ""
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

    private func mutateFrame(id: String, _ mutation: (inout KeyframeSpec) -> Bool) {
        guard var recipe = store.recipe,
              let idx = recipe.keyframes.firstIndex(where: { $0.id == id }) else { return }
        if mutation(&recipe.keyframes[idx]) {
            store.recipe = recipe
            store.markRecipeDirty()
        }
    }

    @ViewBuilder
    private var frameInspectorForm: some View {
        if let recipe = store.recipe,
           let frame = activeFrame,
           recipe.keyframes.contains(where: { $0.id == frame.id }) {
            let driver = recipe.schedule.effectiveDriver
            let frameID = frame.id

            Form {
                Section {
                    if driver == .solar {
                        Picker(store.t("太阳阶段", "Sun Stage"), selection: Binding(
                            get: {
                                store.recipe?.keyframes.first(where: { $0.id == frameID })?.effectiveSolarPhase ?? .noon
                            },
                            set: { newPhase in
                                mutateFrame(id: frameID) { kf in
                                    guard kf.effectiveSolarPhase != newPhase || kf.solarPhase == nil else { return false }
                                    kf.solarPhase = newPhase
                                    kf.time = newPhase.defaultTime
                                    store.currentMinute = Double(newPhase.defaultTime.minutesSinceMidnight)
                                    return true
                                }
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
                                get: {
                                    store.recipe?.keyframes.first(where: { $0.id == frameID })?.time
                                        ?? (try! TimeOfDay(hour: 12, minute: 0))
                                },
                                set: { newTime in
                                    mutateFrame(id: frameID) { kf in
                                        guard kf.time != newTime else { return false }
                                        kf.time = newTime
                                        store.currentMinute = Double(newTime.minutesSinceMidnight)
                                        return true
                                    }
                                }
                            )
                        )
                    }

                    if let dims = store.frameDimensions[frameID] {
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
                                get: { store.recipe?.keyframes.first(where: { $0.id == frameID })?.light ?? "" },
                                set: { newVal in
                                    mutateFrame(id: frameID) { kf in
                                        guard kf.light != newVal else { return false }
                                        kf.light = newVal
                                        return true
                                    }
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
                                get: { store.recipe?.keyframes.first(where: { $0.id == frameID })?.action ?? "" },
                                set: { newVal in
                                    mutateFrame(id: frameID) { kf in
                                        guard kf.action != newVal else { return false }
                                        kf.action = newVal
                                        return true
                                    }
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
                    if recipe.mode == .lighting,
                       let qa = store.qaReport?.frames.first(where: { $0.frameID == frameID }) {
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
                        get: { store.recipe?.keyframes.first(where: { $0.id == frameID })?.reference ?? .anchor },
                        set: { newVal in
                            mutateFrame(id: frameID) { kf in
                                guard kf.reference != newVal else { return false }
                                kf.reference = newVal
                                return true
                            }
                        }
                    )) {
                        Text(store.t("只参照母图", "Anchor only")).tag(ReferenceStrategy.anchor)
                        Text(store.t("参照母图和上一幕", "Anchor and previous scene")).tag(ReferenceStrategy.anchorAndPrevious)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.t("专属画面描述（可选）", "Custom Prompt Override"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.keyframes.first(where: { $0.id == frameID })?.promptOverride ?? "" },
                                set: { newVal in
                                    let normalized: String? = newVal.isEmpty ? nil : newVal
                                    mutateFrame(id: frameID) { kf in
                                        guard kf.promptOverride != normalized else { return false }
                                        kf.promptOverride = normalized
                                        return true
                                    }
                                }
                            ),
                            prompt: Text(store.t("留空则自动沿用整体画风...", "Leave empty to use overall style...")),
                            axis: .vertical
                        )
                        .lineLimit(2...5)
                        .studioFormInputField(width: nil)
                    }

                    HStack(spacing: 8) {
                        Button {
                            store.generateFrames(targetFrameID: frameID)
                        } label: {
                            Label(store.t("重画这一张", "Redraw"), systemImage: "sparkles")
                                .frame(maxWidth: .infinity)
                        }
                        .studioPrimaryButton()
                        .controlSize(.small)
                        .disabled(store.isBusy || store.isGeneratingFrames)

                        Button {
                            store.importFrameImage(for: frameID)
                        } label: {
                            Label(store.t("换照片...", "Import..."), systemImage: "photo.on.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                    }
                } header: {
                    Text(store.t("生成与微调", "Generate & Refine"))
                }

                Section {
                    let versions = store.historyByFrame[frameID] ?? []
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
                                    store.restoreHistoryVersion(version, for: frameID)
                                }
                                .studioSecondaryButton()
                                .controlSize(.mini)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    store.deleteHistoryVersion(version, for: frameID)
                                } label: {
                                    Label(store.t("删除", "Delete"), systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    store.restoreHistoryVersion(version, for: frameID)
                                } label: {
                                    Label(store.t("恢复", "Restore"), systemImage: "arrow.uturn.backward")
                                }
                                .tint(.green)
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

    private func closestKeyframe(to target: TimeOfDay, in frames: [KeyframeSpec]) -> KeyframeSpec? {
        frames.min(by: { a, b in
            let da = min(abs(a.time.minutesSinceMidnight - target.minutesSinceMidnight), 1440 - abs(a.time.minutesSinceMidnight - target.minutesSinceMidnight))
            let db = min(abs(b.time.minutesSinceMidnight - target.minutesSinceMidnight), 1440 - abs(b.time.minutesSinceMidnight - target.minutesSinceMidnight))
            return da < db
        })
    }

    private func guide(_ label: String, _ prompt: String, _ key: WritableKeyPath<StyleBible, String?>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: Binding(
                get: { store.recipe?.styleBible[keyPath: key] ?? "" },
                set: { text in
                    store.recipe?.styleBible[keyPath: key] = text.isEmpty ? nil : text
                    store.markRecipeDirty()
                }
            ), prompt: Text(prompt), axis: .vertical)
            .lineLimit(2...5)
            .studioFormInputField(width: nil)
        }
    }

    private var referenceImages: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let anchor = store.recipe?.references?.anchorImage {
                referenceRow(anchor) { store.recipe?.references?.anchorImage = nil }
            }
            ForEach(store.recipe?.references?.characterSheets ?? [], id: \.self) { path in
                referenceRow(path) { store.recipe?.references?.characterSheets.removeAll { $0 == path } }
            }
            Button(store.t("添加角色参考图…", "Add Character Reference…")) {
                store.importReference(role: .characterSheet)
            }
            .studioSecondaryButton()
            .controlSize(.small)
            Text(store.t("参考图会随生图请求发送。移除关联会保留本地文件。",
                         "References are sent with drawing requests. Unlinking keeps local files."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func referenceRow(_ path: String, unlink: @escaping () -> Void) -> some View {
        HStack {
            if let url = try? store.workspace?.resolveReferenceImageURL(path), let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 36, height: 32)
            }
            Text(URL(fileURLWithPath: path).lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button {
                unlink()
                store.markRecipeDirty()
            } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.plain)
            .help(store.t("移除关联", "Unlink"))
        }
    }

    @ViewBuilder
    private var projectInspectorForm: some View {
        if let recipe = store.recipe {
            let sortedFrames = store.sortedKeyframes

            Form {
                Section {
                    LabeledContent(store.t("名称", "Title")) {
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.title ?? "" },
                                set: { newVal in
                                    guard store.recipe?.title != newVal else { return }
                                    store.recipe?.title = newVal
                                    if !newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        store.markRecipeDirty()
                                    }
                                }
                            ),
                            prompt: Text(store.t("给这套壁纸起个名字", "Wallpaper title"))
                        )
                        .studioFormInputField(width: 190)
                    }

                    Picker(store.t("变化方式", "Style"), selection: Binding(
                        get: { store.recipe?.mode ?? .lighting },
                        set: { newMode in
                            guard var r = store.recipe, r.mode != newMode else { return }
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
                            guard store.recipe?.schedule.effectiveDriver != newDriver else { return }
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
                                set: { newVal in
                                    guard store.recipe?.schedule.targetFrameCount != newVal else { return }
                                    store.recipe?.schedule.targetFrameCount = newVal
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

                    if recipe.mode == .lighting && recipe.schedule.effectiveDriver == .time {
                        Toggle(
                            store.t("夜间保持画面静止（省体积）", "Hold Night Static (Smaller File)"),
                            isOn: Binding(
                                get: { store.recipe?.schedule.effectiveHoldNightPlateau ?? true },
                                set: { newVal in
                                    guard store.recipe?.schedule.effectiveHoldNightPlateau != newVal else { return }
                                    store.recipe?.schedule.holdNightPlateau = newVal
                                    store.markRecipeDirty()
                                }
                            )
                        )

                        if recipe.schedule.effectiveHoldNightPlateau {
                            TimeOfDayPicker(
                                title: store.t("开始静止", "Night Starts"),
                                time: Binding(
                                    get: { store.recipe?.schedule.nightRange.start ?? (try! TimeOfDay(hour: 20, minute: 0)) },
                                    set: { newVal in
                                        guard store.recipe?.schedule.nightRange.start != newVal else { return }
                                        store.recipe?.schedule.nightRange.start = newVal
                                        store.markRecipeDirty()
                                    }
                                )
                            )
                            TimeOfDayPicker(
                                title: store.t("恢复变化", "Day Resumes"),
                                time: Binding(
                                    get: { store.recipe?.schedule.nightRange.end ?? (try! TimeOfDay(hour: 8, minute: 0)) },
                                    set: { newVal in
                                        guard store.recipe?.schedule.nightRange.end != newVal else { return }
                                        store.recipe?.schedule.nightRange.end = newVal
                                        store.markRecipeDirty()
                                    }
                                )
                            )
                        }
                    }
                } header: {
                    Text(store.t("壁纸模式", "Wallpaper Mode"))
                } footer: {
                    Text(recipe.schedule.effectiveDriver == .solar
                         ? store.t("随日出日落：系统将根据你所在城市一年四季的真实天色自动切换，无需后台常驻。", "Solar mode follows your local city's real sunrise and sunset all year with zero battery drain.")
                         : store.t("按 24 小时：按每一幕设定的具体时间切换；如含午夜星空变化，可关闭「夜间保持画面静止」。", "24-hour clock follows each moment's exact time. Turn off Hold Night Static for midnight/aurora transitions."))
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
                                set: { newVal in
                                    guard store.recipe?.styleBible.artStyle != newVal else { return }
                                    store.recipe?.styleBible.artStyle = newVal
                                    store.markRecipeDirty()
                                }
                            ),
                            prompt: Text(store.t("例如：温暖日系水彩插画...", "Describe the unified art style...")),
                            axis: .vertical
                        )
                        .lineLimit(2...4)
                        .studioFormInputField(width: nil)
                    }

                    guide(store.t("角色设定", "Character"), store.t("外貌、服装、标志性物件", "Features, clothing and props"), \.characterGuide)
                    guide(store.t("场景设定", "Scene"), store.t("机位、构图和固定物件", "Camera, composition and layout"), \.sceneGuide)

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
                                    guard store.recipe?.styleBible.lockedElements.indices.contains(idx) == true else { return }
                                    store.recipe?.styleBible.lockedElements.remove(at: idx)
                                    store.markRecipeDirty()
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    guard store.recipe?.styleBible.lockedElements.indices.contains(idx) == true else { return }
                                    store.recipe?.styleBible.lockedElements.remove(at: idx)
                                    store.markRecipeDirty()
                                } label: {
                                    Label(store.t("删除", "Delete"), systemImage: "trash")
                                }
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
                    referenceImages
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

                        Button(store.t("进入 AI 创作…", "Create with AI…")) {
                            store.startCreation(idea: ideaPrompt)
                        }
                        .studioSecondaryButton()
                        .disabled(!store.canStartCreation)
                    }
                } header: {
                    Text(store.t("AI 灵感助手", "AI Storyboard Helper"))
                }

                if !sortedFrames.isEmpty {
                    Section {
                        StaticCoversPreviewGrid(store: store) { frame in
                            store.selectFrame(frame)
                        }
                    } header: {
                        Text(store.t("静态外观与访达封面", "Static & Finder Covers"))
                    } footer: {
                        Text(store.t(
                            "仅当系统设为「浅色(静态)」「深色(静态)」或访达显示文件缩略图时生效，不影响全天动态切换。",
                            "Only used when macOS is set to Light/Dark Still mode or for Finder thumbnails; does not affect dynamic playback."
                        ))
                    }
                }

                Section {
                    DisclosureGroup(store.t("模型与分辨率偏好（高级）", "Model & Resolution (Advanced)"), isExpanded: $showAdvancedModel) {
                        Picker(store.t("画质档位", "Quality"), selection: Binding(
                            get: { store.recipe?.canvas.imageSize ?? .k2 },
                            set: { newVal in
                                guard store.recipe?.canvas.imageSize != newVal else { return }
                                store.recipe?.canvas.imageSize = newVal
                                store.markRecipeDirty()
                            }
                        )) {
                            ForEach(ImageSizePreset.allCases, id: \.self) { size in
                                Text(size.rawValue).tag(size)
                            }
                        }
                        .pickerStyle(.segmented)

                        LabeledContent(store.t("当前生图引擎", "Image Model")) {
                            Text("\(store.imagePreset.displayName(in: store.appLanguage)) · \(store.imageModel)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        LabeledContent(store.t("当前编剧模型", "Storyteller")) {
                            Text("\(store.storytellerPreset.displayName(in: store.appLanguage)) · \(store.storytellerModel)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Button {
                            store.selectedSettingsTab = .image
                            openSettings()
                        } label: {
                            Label(store.t("在偏好设置中切换模型与密钥...", "Configure Models & Keys in Settings..."), systemImage: "gearshape")
                                .frame(maxWidth: .infinity)
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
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
