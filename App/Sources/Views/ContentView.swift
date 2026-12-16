import DynamicStoryCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.openSettings) private var openSettings

    @State private var isCanvasDropTargeted: Bool = false
    @State private var targetedSidebarFrameID: String?
    @State private var isWelcomeDropTargeted: Bool = false

    private var activeFrame: KeyframeSpec? {
        guard let recipe = store.recipe else { return nil }
        if let selected = store.selectedFrameID,
           let match = recipe.keyframes.first(where: { $0.id == selected }) {
            return match
        }
        return store.activeKeyframeAtCurrentTime ?? recipe.keyframes.first
    }

    var body: some View {
        Group {
            if store.workspace != nil && store.recipe != nil {
                singleCanvasStudio
                    .transition(.opacity)
            } else {
                welcomeView
                    .navigationTitle(store.t("动态叙事壁纸", "Dynamic Story Wallpaper"))
                    .navigationSubtitle("")
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.22), value: store.workspace == nil)
        .overlay(alignment: .bottom) {
            floatingToastOverlay
        }
        .sheet(item: $store.creationSession, onDismiss: store.presentQueuedReview) { session in
            CreationSheet(store: store, session: session)
        }
        .sheet(item: $store.generationReview) { review in
            GenerationReviewSheet(store: store, frameIDs: review.frameIDs, isBatch: review.isBatch) { instruction in
                store.confirmGeneration(review, instruction: instruction)
            }
        }
        .sheet(isPresented: $store.showContinuityReview, onDismiss: store.presentQueuedReview) {
            ContinuityReviewSheet(store: store) { id in
                store.reviewAfterDismiss = id
                store.showContinuityReview = false
            }
        }
        .sheet(isPresented: $store.showExportSheet) {
            ExportSheetView(store: store)
                .frame(width: 580, height: 556)
        }
        .alert(
            store.t("正在后台绘制壁纸", "AI Drawing in Progress"),
            isPresented: $store.showConfirmLeaveWhileGenerating
        ) {
            Button(store.t("继续绘制", "Keep Drawing"), role: .cancel) {}
            Button(store.t("停止并返回主页", "Stop & Go Home"), role: .destructive) {
                store.returnToHome(forceStopGeneration: true)
            }
        } message: {
            Text(store.t(
                "已画好的画面会自动保留在项目文件夹中；返回主页会中止尚未完成的绘制任务。",
                "Already completed frames are safely saved in the project folder. Returning home will cancel remaining frames."
            ))
        }
        .onAppear {
            if store.pendingAutoOpenSettings {
                store.pendingAutoOpenSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    openSettings()
                }
            }
        }
    }

    // MARK: - Apple Single-Canvas Studio (Keynote / Photos IA)

    private var singleCanvasStudio: some View {
        NavigationSplitView {
            keyframeSidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 244, max: 288)
        } detail: {
            stageCanvasView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(store.recipe?.title ?? store.t("动态叙事壁纸", "Dynamic Story Wallpaper"))
                .navigationSubtitle(studioSubtitle)
                .inspector(isPresented: $store.showInspector) {
                    InspectorPanelView(store: store, activeFrame: activeFrame)
                        .inspectorColumnWidth(min: 300, ideal: 336, max: 400)
                }
                .overlay {
                    if store.isBusy && !store.showExportSheet {
                        // Compact non-blocking pill for short utility tasks (e.g. storyboard LLM / QA)
                        VStack {
                            Spacer()
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(store.busyMessage.isEmpty ? store.t("处理中...", "Working...") : store.busyMessage)
                                    .font(.callout.weight(.medium))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .studioGlassCapsule()
                            .shadow(color: .black.opacity(0.20), radius: 12, y: 4)
                            .padding(.bottom, 86)
                        }
                        .allowsHitTesting(false)
                    }
                }
        }
        .toolbar {
            studioToolbarContent
        }
    }

    @ToolbarContentBuilder
    private var studioToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                store.requestReturnHome()
            } label: {
                Label(store.t("项目", "Projects"), systemImage: "chevron.backward")
                    .labelStyle(.titleAndIcon)
            }
            .help(store.t("返回项目主页（⇧⌘H）", "Back to Projects (⇧⌘H)"))
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button { store.startCreation() } label: {
                Label(store.t("AI 创作", "Create with AI"), systemImage: "sparkles")
                    .labelStyle(.titleAndIcon)
            }
            .disabled(!store.canStartCreation)
            .help(store.t("构思方向与全天分镜（⌥⌘N）", "Develop an idea and storyboard (⌥⌘N)"))

            Button {
                store.stopTimelinePlayback()
                store.showContinuityReview = true
            } label: {
                Label(store.t("审片", "Review"), systemImage: "rectangle.split.2x1")
            }
            .disabled(store.frameImages.isEmpty || !store.canStartCreation)
            .help(store.t("对照上一幕或母图，检查连续性", "Compare against the previous frame or anchor"))
            Button {
                store.reloadFromDisk(forceRecipeReload: true)
                store.showToast(store.t("已同步文件夹最新内容", "Synced latest folder contents"))
            } label: {
                Label(store.t("刷新", "Reload"), systemImage: "arrow.clockwise")
            }
            .help(store.t("重新读取项目文件夹（同步外部 AI 助手的改动，⌘R）", "Reload project folder (⌘R)"))

            Button {
                store.promptOpenProject()
            } label: {
                Label(store.t("打开", "Open"), systemImage: "folder")
            }
            .help(store.t("打开其他壁纸项目（⌘O）", "Open another project (⌘O)"))
        }

        if #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                store.presentExport()
            } label: {
                Label(store.t("导出壁纸", "Export"), systemImage: "square.and.arrow.up")
            }
            .studioPrimaryButton()
            .help(store.t("合成 macOS 原生动态壁纸 (.heic)（⌘E）", "Export native macOS dynamic wallpaper (⌘E)"))
        }

        if #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                openSettings()
            } label: {
                Label(store.t("偏好设置", "Settings"), systemImage: "gearshape")
            }
            .help(store.t("打开偏好设置（语言与 API 密钥，⌘,）", "Settings — Language & API Keys (⌘,)"))

            Button {
                withAnimation(.snappy) {
                    store.showInspector.toggle()
                }
            } label: {
                Label(store.t("详情栏", "Inspector"), systemImage: "sidebar.trailing")
            }
            .help(store.t("显示或收起右侧编辑栏（⌥⌘I）", "Toggle Inspector (⌥⌘I)"))
        }
    }

    private var studioSubtitle: String {
        guard let recipe = store.recipe else { return "" }
        let driver = store.driverLabel(recipe.schedule.effectiveDriver)
        let mode = store.modeLabel(recipe.mode)
        return "\(mode) · \(driver)"
    }

    // MARK: - Left Sidebar: Keynote-Style Keyframe Filmstrip

    private var keyframeSidebar: some View {
        let frames = store.sortedKeyframes
        let driver = store.recipe?.schedule.effectiveDriver ?? .time
        let lightCoverID = closestFrameID(to: store.recipe?.schedule.lightAppearanceFrame, in: frames)
        let darkCoverID = closestFrameID(to: store.recipe?.schedule.darkAppearanceFrame, in: frames)

        // The List writes on user selection. Timeline highlights only update the getter.
        let selection = Binding<String?>(
            get: { store.selectedFrameID },
            set: { newID in
                guard let frame = frames.first(where: { $0.id == newID }) else { return }
                store.selectFrame(frame)
            }
        )
        return List(selection: selection) {
            Section {
                ForEach(Array(frames.enumerated()), id: \.element.id) { idx, kf in
                    sidebarFrameRow(
                        index: idx + 1,
                        kf: kf,
                        driver: driver,
                        isLightCover: kf.id == lightCoverID,
                        isDarkCover: kf.id == darkCoverID,
                        isDropTargeted: targetedSidebarFrameID == kf.id
                    )
                    .tag(kf.id)
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            store.selectFrame(kf)
                        }
                    )
                    .onDrop(of: [.fileURL], isTargeted: Binding(
                        get: { targetedSidebarFrameID == kf.id },
                        set: { targeted in
                            if targeted {
                                targetedSidebarFrameID = kf.id
                            } else if targetedSidebarFrameID == kf.id {
                                targetedSidebarFrameID = nil
                            }
                        }
                    )) { providers in
                        handleImageDrop(providers: providers, for: kf.id)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: frames.count > 2) {
                        if frames.count > 2 {
                            Button(role: .destructive) {
                                store.deleteKeyframe(id: kf.id)
                            } label: {
                                Label(store.t("删除", "Delete"), systemImage: "trash")
                            }
                        }
                        Button {
                            store.generateFrames(targetFrameID: kf.id)
                        } label: {
                            Label(store.t("重画", "Redraw"), systemImage: "sparkles")
                        }
                        .tint(.blue)
                        .disabled(store.isGeneratingFrames)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            store.recipe?.schedule.lightAppearanceFrame = kf.time
                            store.markRecipeDirty()
                            store.showToast(store.t("已设为浅色桌面封面", "Set as Light Cover"))
                        } label: {
                            Label(store.t("浅色封面", "Light Cover"), systemImage: "sun.max.fill")
                        }
                        .tint(.orange)

                        Button {
                            store.recipe?.schedule.darkAppearanceFrame = kf.time
                            store.markRecipeDirty()
                            store.showToast(store.t("已设为深色桌面封面", "Set as Dark Cover"))
                        } label: {
                            Label(store.t("深色封面", "Dark Cover"), systemImage: "moon.fill")
                        }
                        .tint(.indigo)
                    }
                    .contextMenu {
                        Button(store.t("设为浅色桌面封面", "Set as Light Cover")) {
                            store.recipe?.schedule.lightAppearanceFrame = kf.time
                            store.markRecipeDirty()
                            store.showToast(store.t("已设为浅色桌面封面", "Set as Light Cover"))
                        }
                        Button(store.t("设为深色桌面封面", "Set as Dark Cover")) {
                            store.recipe?.schedule.darkAppearanceFrame = kf.time
                            store.markRecipeDirty()
                            store.showToast(store.t("已设为深色桌面封面", "Set as Dark Cover"))
                        }
                        Divider()
                        Button(store.t("重画这一张", "Redraw This Frame")) {
                            store.generateFrames(targetFrameID: kf.id)
                        }
                        Button(store.t("替换为本地照片...", "Replace with Photo...")) {
                            store.importFrameImage(for: kf.id)
                        }
                        Divider()
                        Button(store.t("删除这一幕", "Delete Moment"), role: .destructive) {
                            store.deleteKeyframe(id: kf.id)
                        }
                        .disabled(frames.count <= 2)
                    }
                }
            } header: {
                Text(store.t("全天画面（\(frames.count) 幕）", "Moments (\(frames.count))"))
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Divider()

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            store.addKeyframe()
                        } label: {
                            Label(store.t("添加一幕", "Add"), systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if let ws = store.workspace {
                            Button {
                                store.revealInFinder(path: ws.rootURL.path)
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(store.t("在访达中打开项目文件夹（⇧⌘R）", "Reveal Project Folder (⇧⌘R)"))
                        }
                    }

                    if store.isGeneratingFrames {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tint)
                                    .symbolEffect(.pulse, isActive: true)
                                Text(store.t(
                                    "正在绘制 \(min(store.generationCompletedCount + 1, max(1, store.generationTotalCount))) / \(store.generationTotalCount)",
                                    "Drawing \(min(store.generationCompletedCount + 1, max(1, store.generationTotalCount))) of \(store.generationTotalCount)"
                                ))
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                Spacer()
                                Button {
                                    store.cancelGeneration()
                                } label: {
                                    Text(store.t("停止", "Stop"))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                            ProgressView(
                                value: Double(store.generationCompletedCount),
                                total: Double(max(1, store.generationTotalCount))
                            )
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                    } else if store.missingFrameCount > 0 {
                        let hasAnchor = !store.frameImages.isEmpty
                        Button {
                            store.generateFrames()
                        } label: {
                            Label(
                                hasAnchor
                                    ? store.t("确认并补齐 \(store.missingFrameCount) 张画面", "Generate \(store.missingFrameCount) Remaining")
                                    : store.t("试画选中的一幕", "Try Selected Frame"),
                                systemImage: "sparkles"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .studioPrimaryButton()
                        .controlSize(.small)
                        .disabled(store.isBusy || store.isGeneratingFrames)
                    } else {
                        if store.canvas?.canDraw == false || store.qaReport?.passed == false {
                            Button { store.presentExport() } label: {
                                Label(store.t("查看待处理画面", "Review flagged frames"), systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            .buttonStyle(.plain)
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: "photo.stack").foregroundStyle(.secondary)
                                Text(store.t("已添加 \(frames.count) 幕画面", "\(frames.count) scenes added"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .background(.bar)
        }
    }

    private func sidebarFrameRow(
        index: Int,
        kf: KeyframeSpec,
        driver: ScheduleDriver,
        isLightCover: Bool,
        isDarkCover: Bool,
        isDropTargeted: Bool
    ) -> some View {
        let qaStatus: QAStatus? = (store.recipe?.mode == .lighting)
            ? store.qaReport?.frames.first(where: { $0.frameID == kf.id })?.status
            : nil
        let hasImg = store.frameImages[kf.id] != nil
        let isDrawingThis = store.activeGenerationFrameID == kf.id
        let isQueuedThis = store.queuedGenerationFrameIDs.contains(kf.id) && !isDrawingThis

        return HStack(spacing: 10) {
            ZStack(alignment: .topTrailing) {
                if isDrawingThis {
                    GenerationShimmerView(compact: true)
                        .frame(width: 72, height: 41)
                } else if let thumb = store.frameThumbnails[kf.id] ?? store.frameImages[kf.id] {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                        .frame(width: 72, height: 41)
                        .clipped()
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.quaternary.opacity(0.55))
                        .frame(width: 72, height: 41)
                        .overlay {
                            Image(systemName: isQueuedThis ? "clock" : "photo")
                                .font(.caption)
                                .foregroundStyle(isQueuedThis ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        }
                }

                if !isDrawingThis {
                    Circle()
                        .fill(statusColor(qaStatus, hasImage: hasImg))
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.black.opacity(0.45), lineWidth: 0.8))
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isDropTargeted ? 2 : 0.75)
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if driver == .solar {
                        let phase = kf.effectiveSolarPhase
                        Image(systemName: store.solarPhaseIcon(phase))
                            .font(.caption2)
                            .foregroundStyle(solarPhaseColor(phase))
                        Text(store.solarPhaseLabel(phase))
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                    } else {
                        Text(kf.time.formatted)
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                        Text("#\(index)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 2)

                    if isLightCover {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange.opacity(0.85))
                            .help(store.t("浅色模式静态封面", "Light Appearance Static Cover"))
                    }
                    if isDarkCover {
                        Image(systemName: "moon.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.indigo.opacity(0.9))
                            .help(store.t("深色模式静态封面", "Dark Appearance Static Cover"))
                    }
                }
                Text(kf.light.isEmpty ? kf.action : kf.light)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: - Center: Unobstructed 16:9 Darkroom Stage & Live Timeline Deck

    private var stageCanvasView: some View {
        let recipe = store.recipe!
        let driver = recipe.schedule.effectiveDriver
        let sample = store.currentCanvasSample

        return VStack(spacing: 12) {
            // Unobstructed Stage Header Bar (never overlaps the wallpaper's Menu Bar / Notch area!)
            HStack(spacing: 8) {
                stageContextBadge(recipe: recipe, sample: sample)

                Spacer(minLength: 6)

                Toggle(isOn: $store.showSafeAreaOverlay) {
                    Label(store.t("安全区", "Safe Area"), systemImage: "viewfinder")
                        .font(.callout)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .toggleStyle(.button)
                .buttonStyle(.bordered)
                .tint(store.showSafeAreaOverlay ? .accentColor : nil)
                .controlSize(.small)
                .help(store.t("显示/隐藏菜单栏、刘海、程序坞与 16:10 裁切参考线（⇧⌘G）", "Toggle desktop safe area guides (⇧⌘G)"))

                if recipe.mode == .lighting {
                    Divider()
                        .frame(height: 14)

                    Button {
                        store.runQA(autoAlign: false)
                    } label: {
                        Label(store.t("对齐检查", "Check"), systemImage: "checkmark.shield")
                            .font(.callout)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isBusy || store.isGeneratingFrames)
                    .help(store.t("检测各帧与底图的像素偏移（⇧⌘K）", "Check frame alignment against anchor (⇧⌘K)"))

                    Button {
                        store.runQA(autoAlign: true)
                    } label: {
                        Label(store.t("自动校准", "Auto-Align"), systemImage: "wand.and.stars")
                            .font(.callout)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isBusy || store.isGeneratingFrames)
                    .help(store.t("自动修正 6 像素以内的微小偏移（⌥⌘K）", "Automatically align minor shifts (⌥⌘K)"))
                }
            }
            .padding(.horizontal, 4)

            // Pure Unobstructed 16:9 Darkroom Viewport
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.08, blue: 0.095))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                isCanvasDropTargeted ? Color.accentColor : Color.white.opacity(0.08),
                                lineWidth: isCanvasDropTargeted ? 2.5 : 1
                            )
                    )

                liveStageArtwork(recipe: recipe, sample: sample)

                if isCanvasDropTargeted {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .overlay {
                            Label(
                                store.t("松开以替换当前这一幕的画面", "Drop to Replace Current Moment Image"),
                                systemImage: "photo.badge.arrow.down"
                            )
                            .font(.headline)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .studioGlassCapsule()
                        }
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [.fileURL], isTargeted: $isCanvasDropTargeted) { providers in
                guard let targetID = activeFrame?.id else { return false }
                return handleImageDrop(providers: providers, for: targetID)
            }

            // Non-blocking floating Liquid Glass background generation pill (never covers the artwork)
            if store.isGeneratingFrames {
                let drawingFrame = store.sortedKeyframes.first(where: { $0.id == store.activeGenerationFrameID })
                let drawingLabel = drawingFrame.map { momentShortLabel($0, driver: driver) } ?? ""
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                        .symbolEffect(.pulse, isActive: true)

                    Text(store.t(
                        "正在后台绘制第 \(min(store.generationCompletedCount + 1, max(1, store.generationTotalCount))) / \(store.generationTotalCount) 幕\(drawingLabel.isEmpty ? "" : "（\(drawingLabel)）")",
                        "Drawing \(min(store.generationCompletedCount + 1, max(1, store.generationTotalCount))) of \(store.generationTotalCount)\(drawingLabel.isEmpty ? "" : " (\(drawingLabel))")"
                    ))
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)

                    ProgressView(
                        value: Double(store.generationCompletedCount),
                        total: Double(max(1, store.generationTotalCount))
                    )
                    .frame(width: 96)
                    .controlSize(.small)

                    Spacer(minLength: 0)

                    Button(role: .cancel) {
                        store.cancelGeneration()
                    } label: {
                        Text(store.t("停止", "Stop"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .studioGlassCapsule()
            }

            // Floating Liquid Glass Bottom Timeline Deck
            HStack(spacing: 12) {
                // Transport controls: Prev / Play-Pause / Next
                HStack(spacing: 4) {
                    Button {
                        store.stepKeyframe(delta: -1)
                    } label: {
                        Image(systemName: "backward.frame.fill")
                            .font(.caption.weight(.semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(store.t("上一幕（⌘[）", "Previous Moment (⌘[)"))

                    Button {
                        store.toggleTimelinePlayback()
                    } label: {
                        Image(systemName: store.isPlayingTimeline ? "pause.fill" : "play.fill")
                            .font(.callout.weight(.semibold))
                            .frame(width: 22, height: 22)
                    }
                    .studioPrimaryButton()
                    .help(store.t("预览全天变化（⌥⌘P）", "Preview Full Day Cycle (⌥⌘P)"))

                    Button {
                        store.stepKeyframe(delta: 1)
                    } label: {
                        Image(systemName: "forward.frame.fill")
                            .font(.caption.weight(.semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(store.t("下一幕（⌘]）", "Next Moment (⌘])"))
                }

                // Crisp Solar / 24-Hour Time Readout
                let clampedMinute = min(1439, max(0, Int(store.currentMinute.rounded(.down))))
                let currentTOD = TimeOfDay(minutesSinceMidnight: clampedMinute)
                let inferredPhase = SolarPhase.inferred(from: currentTOD)
                if driver == .solar {
                    HStack(spacing: 6) {
                        Image(systemName: store.solarPhaseIcon(inferredPhase))
                            .font(.body)
                            .foregroundStyle(solarPhaseColor(inferredPhase))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(store.solarPhaseLabel(inferredPhase))
                                .font(.system(.callout, design: .rounded).weight(.semibold))
                                .lineLimit(1)
                            Text(currentTOD.formatted)
                                .font(.system(.caption2, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minWidth: 88, alignment: .leading)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: store.solarPhaseIcon(inferredPhase))
                            .font(.callout)
                            .foregroundStyle(solarPhaseColor(inferredPhase))
                            .frame(width: 16)
                        Text(currentTOD.formatted)
                            .font(.system(size: 19, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    .frame(width: 82, alignment: .leading)
                }

                // Continuous Real-Time Atmospheric Sky Scrubber (generous horizontal room for precision dragging)
                let callout = driver == .solar
                    ? "\(store.solarPhaseLabel(inferredPhase)) · \(currentTOD.formatted)"
                    : currentTOD.formatted
                TimelineScrubberView(
                    currentMinute: store.currentMinute,
                    keyframes: store.sortedKeyframes,
                    activeFrameID: sample?.activeFrameID ?? store.selectedFrameID,
                    hasImageForFrame: { store.frameImages[$0] != nil },
                    driver: driver,
                    scrubCalloutText: callout,
                    onScrub: { newMinute in
                        store.scrub(to: newMinute)
                    }
                )

                // Compact Driver Switcher Icon -> Opens Wallpaper Inspector
                Button {
                    withAnimation(.snappy) {
                        store.showInspector = true
                        store.inspectorTab = .project
                    }
                } label: {
                    Image(systemName: driver == .solar ? "sun.horizon.fill" : "clock")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(.quaternary.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .help(
                    driver == .solar
                        ? store.t("当前：随日出日落（点击切换设置）", "Mode: Sunrise & Sunset (click to configure)")
                        : store.t("当前：按 24 小时（点击切换设置）", "Mode: 24-Hour Clock (click to configure)")
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .studioGlassSurface(cornerRadius: 18)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private func stageContextBadge(recipe: Recipe, sample: TimelineSample?) -> some View {
        HStack(spacing: 8) {
            if let sample,
               recipe.mode == .lighting,
               sample.fromFrameID != sample.toFrameID,
               sample.weight > 0.01 && sample.weight < 0.99,
               let fromKF = recipe.keyframes.first(where: { $0.id == sample.fromFrameID }),
               let toKF = recipe.keyframes.first(where: { $0.id == sample.toFrameID }) {
                let pct = Int((sample.weight * 100).rounded())
                HStack(spacing: 5) {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("\(momentShortLabel(fromKF, driver: recipe.schedule.effectiveDriver)) → \(momentShortLabel(toKF, driver: recipe.schedule.effectiveDriver)) · \(pct)%")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.55), in: Capsule())
                .layoutPriority(1)
            } else if let frame = activeFrame {
                Text(momentShortLabel(frame, driver: recipe.schedule.effectiveDriver))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.quaternary.opacity(0.55), in: Capsule())
                    .layoutPriority(1)
            }
        }
    }

    private func momentShortLabel(_ kf: KeyframeSpec, driver: ScheduleDriver) -> String {
        if driver == .solar {
            return store.solarPhaseLabel(kf.effectiveSolarPhase)
        }
        return kf.time.formatted
    }

    @ViewBuilder
    private func liveStageArtwork(recipe: Recipe, sample: TimelineSample?) -> some View {
        let fromID = sample?.fromFrameID ?? activeFrame?.id
        let toID = sample?.toFrameID
        let weight = sample?.weight ?? 0.0

        let fromImg = fromID.flatMap { store.frameImages[$0] }
        let toImg = toID.flatMap { store.frameImages[$0] }
        let isViewingActivelyDrawingFrame = (activeFrame?.id != nil && activeFrame?.id == store.activeGenerationFrameID)

        if isViewingActivelyDrawingFrame {
            GenerationShimmerView(
                compact: false,
                title: store.t("正在绘制这一幕...", "Drawing This Moment..."),
                subtitle: activeFrame.map { "\($0.time.formatted) · \($0.light)" },
                cancelLabel: store.t("停止绘制", "Stop"),
                onCancel: { store.cancelGeneration() }
            )
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .padding(12)
        } else if let baseImg = fromImg ?? activeFrame.flatMap({ store.frameImages[$0.id] }) {
            ZStack {
                Image(nsImage: baseImg)
                    .resizable()
                    .scaledToFit()

                // Live GPU-composited smoothstep lighting transition during real-time scrubbing & playback
                if recipe.mode == .lighting,
                   let nextImg = toImg,
                   fromID != toID,
                   weight > 0.001 {
                    Image(nsImage: nextImg)
                        .resizable()
                        .scaledToFit()
                        .opacity(weight)
                }
            }
            // Match the exporter's linear-light interpolation. Keep the guides outside the blend.
            .drawingGroup(colorMode: .linear)
            .overlay {
                if store.showSafeAreaOverlay {
                    SafeAreaOverlayView(language: store.appLanguage)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .padding(12)
        } else {
            emptyFrameOnboarding(
                for: activeFrame,
                isFirstFrame: store.frameImages.isEmpty
            )
        }
    }

    private func emptyFrameOnboarding(for frame: KeyframeSpec?, isFirstFrame: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: isFirstFrame ? "sparkles.rectangle.stack" : "photo.badge.plus")
                .font(.system(size: 46))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)

            VStack(spacing: 6) {
                Text(isFirstFrame
                     ? store.t("先试画选中的一幕", "Try Your Selected Moment First")
                     : store.t("这一幕还没有画面", "This Moment Needs an Image"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)

                Text(isFirstFrame
                     ? store.t("先试画 1 张底图（或直接拖入你自己的照片），确认风格和桌面留白满意后，再一键生成剩余画面。", "Generate 1 anchor frame (or drag & drop your own photo here) to confirm style and safe areas before generating the rest.")
                     : store.t("你可以用 AI 按设定画出这一张，或直接从访达拖入本地照片到这里。", "Generate this moment with AI, or drag & drop a local photo right onto this canvas."))
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if let id = frame?.id {
                HStack(spacing: 12) {
                    Button {
                        store.generateFrames(targetFrameID: id)
                    } label: {
                        Label(
                            isFirstFrame ? store.t("AI 试画这一幕", "Draw Anchor with AI") : store.t("AI 画出这一张", "Draw This Moment"),
                            systemImage: "sparkles"
                        )
                    }
                    .studioPrimaryButton()
                    .controlSize(.large)
                    .disabled(store.isBusy || store.isGeneratingFrames)

                    Button {
                        store.importFrameImage(for: id)
                    } label: {
                        Label(store.t("导入自己的照片...", "Import Photo..."), systemImage: "photo.on.rectangle")
                    }
                    .studioSecondaryButton()
                    .controlSize(.large)
                }
            }
        }
        .padding(32)
    }

    // MARK: - Welcome View

    private var welcomeView: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(0.09),
                    Color.clear,
                    Color.indigo.opacity(0.07),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        HStack(spacing: 14) {
                            Image(nsImage: NSApplication.shared.applicationIconImage)
                                .resizable().frame(width: 80, height: 80).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(store.t("动态叙事壁纸", "Dynamic Story Wallpaper"))
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                Text(store.t("把一天的光影或故事，做成随时间变化的 Mac 桌面。",
                                             "Turn a day of changing light or a short story into a Mac wallpaper."))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                store.selectedSettingsTab = .general
                                openSettings()
                            } label: {
                                Label(store.t("设置", "Settings"), systemImage: "gearshape")
                            }
                            .studioSecondaryButton()
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(store.t("从示例开始", "Try an example")).font(.headline)
                                Spacer()
                                Text(store.t("无需密钥 · 点击在本机创建可编辑副本", "No API key needed · Click to create an editable local copy"))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(alignment: .top, spacing: 18) {
                                ForEach(ExampleProject.allCases) { example in
                                    ExampleCard(example: example, language: store.appLanguage) { store.openExample(example) }
                                }
                            }
                        }
                        HStack(spacing: 12) {
                            Menu {
                                Button(store.t("光影渐变 · 固定机位照片", "Lighting · Fixed viewpoint")) {
                                    store.promptCreateNewProject(mode: .lighting, driver: .solar)
                                }
                                Button(store.t("连环画 · 分时切换画面", "Story · Separate scenes")) {
                                    store.promptCreateNewProject(mode: .comic, driver: .time)
                                }
                            } label: {
                                Label(store.t("用自己的图片新建", "Start with Your Images"), systemImage: "photo.on.rectangle")
                            }
                            .fixedSize()
                            Button { store.startCreation() } label: {
                                Label(store.t("AI 创作", "Create with AI"), systemImage: "sparkles")
                            }
                            .studioPrimaryButton()
                            .disabled(!store.canStartCreation)
                            Spacer()
                            Button { store.promptOpenProject() } label: {
                                Label(store.t("打开项目…", "Open Project…"), systemImage: "folder")
                            }
                            .studioSecondaryButton()
                            .help(store.t("也可以拖入项目文件夹或 project.json", "You can also drop a project folder or project.json here."))
                        }
                        .controlSize(.large)

                        if !store.recentProjects.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(store.t("最近打开的项目", "Recent Projects"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        ForEach(store.recentProjects) { item in
                                            Button {
                                                store.openProject(at: URL(fileURLWithPath: item.path))
                                            } label: {
                                                HStack(spacing: 10) {
                                                    if let thumb = store.recentProjectThumbnails[item.path] {
                                                        Image(nsImage: thumb)
                                                            .resizable()
                                                            .aspectRatio(16.0 / 9.0, contentMode: .fill)
                                                            .frame(width: 64, height: 36)
                                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                                    } else {
                                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                            .fill(.quaternary)
                                                            .frame(width: 64, height: 36)
                                                            .overlay {
                                                                Image(systemName: "photo")
                                                                    .font(.caption)
                                                                    .foregroundStyle(.secondary)
                                                            }
                                                    }

                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(item.title)
                                                            .font(.subheadline.weight(.medium))
                                                            .lineLimit(1)
                                                        Text("\(store.modeLabel(item.mode)) · \(store.driverLabel(item.driver))")
                                                            .font(.caption2)
                                                            .foregroundStyle(.secondary)
                                                            .lineLimit(1)
                                                    }
                                                }
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 8)
                                                .studioGlassSurface(cornerRadius: 12, interactive: true)
                                            }
                                            .buttonStyle(.plain)
                                            .contextMenu {
                                                Button(store.t("在访达中显示", "Reveal in Finder")) {
                                                    store.revealInFinder(path: item.path)
                                                }
                                                Divider()
                                                Button(role: .destructive) {
                                                    store.removeRecentProject(item)
                                                } label: {
                                                    Label(store.t("从最近列表中移除", "Remove from Recent"), systemImage: "trash")
                                                }
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 2)
                                }
                            }
                            .frame(maxWidth: 880)
                        }

                    }
                    .frame(maxWidth: 880)
                    .padding(.horizontal, 36).padding(.vertical, 26)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .overlay {
            if isWelcomeDropTargeted {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isWelcomeDropTargeted) { providers in
            handleProjectFolderDrop(providers: providers)
        }
    }

    // MARK: - Shared UI & Drag-Drop Helpers

    private func handleImageDrop(providers: [NSItemProvider], for frameID: String) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            guard let fileURL = url else { return }
            Task { @MainActor in
                store.importFrameImage(from: fileURL, for: frameID)
            }
        }
        return true
    }

    private func handleProjectFolderDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            guard let targetURL = url else { return }
            Task { @MainActor in
                store.openProject(at: targetURL)
            }
        }
        return true
    }

    private func closestFrameID(to time: TimeOfDay?, in frames: [KeyframeSpec]) -> String? {
        guard let time, !frames.isEmpty else { return nil }
        return frames.min(by: { a, b in
            let da = min(abs(a.time.minutesSinceMidnight - time.minutesSinceMidnight), 1440 - abs(a.time.minutesSinceMidnight - time.minutesSinceMidnight))
            let db = min(abs(b.time.minutesSinceMidnight - time.minutesSinceMidnight), 1440 - abs(b.time.minutesSinceMidnight - time.minutesSinceMidnight))
            return da < db
        })?.id
    }

    private func solarPhaseColor(_ phase: SolarPhase) -> Color {
        switch phase {
        case .dawn: return .pink
        case .sunrise, .sunset: return .orange
        case .morning, .noon: return .yellow
        case .afternoon: return .orange.opacity(0.85)
        case .dusk: return .purple
        case .night: return .indigo
        }
    }

    @ViewBuilder
    private var floatingToastOverlay: some View {
        if let err = store.errorMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(err)
                    .font(.callout)
                    .lineLimit(2)
                Button {
                    withAnimation(.snappy) { store.errorMessage = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .studioGlassCapsule(tint: .red.opacity(0.18))
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
            .padding(.bottom, store.workspace == nil ? 18 : 86)
        } else if let banner = store.statusBanner {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(banner)
                    .font(.callout)
                    .lineLimit(1)
                Button {
                    withAnimation(.snappy) { store.statusBanner = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .studioGlassCapsule()
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .padding(.bottom, store.workspace == nil ? 18 : 86)
        }
    }

    private func statusColor(_ status: QAStatus?, hasImage: Bool) -> Color {
        switch status {
        case .passed: return .green
        case .autoAligned, .needsAutoAlign: return .orange
        case .rejected, .missing: return .red
        case nil: return hasImage ? .blue : .gray.opacity(0.6)
        }
    }
}

/// Native SwiftUI overlay replicating macOS menu bar / notch, Dock, desktop icons, and 16:10 crop margins.
struct SafeAreaOverlayView: View {
    let language: AppLanguage

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let menuH = h * 0.038
            let notchW = w * 0.13
            let notchH = h * 0.045
            let dockH = h * 0.11
            let iconW = w * 0.08
            let cropInset = w * 0.05

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.red.opacity(0.18))
                    .frame(width: w, height: menuH)

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.red.opacity(0.38))
                    .frame(width: notchW, height: notchH)
                    .offset(x: (w - notchW) / 2.0, y: 0)

                Rectangle()
                    .fill(Color.orange.opacity(0.18))
                    .frame(width: w, height: dockH)
                    .offset(x: 0, y: h - dockH)

                Rectangle()
                    .fill(Color.cyan.opacity(0.12))
                    .frame(width: iconW, height: max(0, h - menuH - dockH))
                    .offset(x: w - iconW, y: menuH)

                Rectangle()
                    .stroke(Color.green.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: max(0, w - cropInset * 2), height: h)
                    .offset(x: cropInset, y: 0)

                Rectangle()
                    .stroke(Color.white.opacity(0.6), lineWidth: 1)
                    .frame(width: max(0, w - cropInset - max(cropInset, iconW)), height: max(0, h - menuH - dockH))
                    .offset(x: cropInset, y: menuH)

                HStack(spacing: 8) {
                    Text(language.t("顶部菜单栏 / 刘海区", "Menu Bar / Notch"))
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.60), in: Capsule())
                        .foregroundStyle(.white)

                    Spacer(minLength: 6)

                    Text(language.t("16:10 裁切边界", "16:10 Crop"))
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.60), in: Capsule())
                        .foregroundStyle(Color.green.opacity(0.95))
                }
                .frame(width: max(0, w - cropInset * 2 - 16))
                .offset(x: cropInset + 8, y: menuH + 6)

                Text(language.t("底部程序坞留白区", "Dock Safe Margin"))
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.60), in: Capsule())
                    .foregroundStyle(.white)
                    .offset(x: cropInset + 8, y: h - dockH - 26)
            }
        }
        .allowsHitTesting(false)
    }
}
