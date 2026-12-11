import DynamicStoryCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: WorkspaceStore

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
            } else {
                welcomeView
            }
        }
        .overlay(alignment: .bottom) {
            floatingToastOverlay
        }
        .sheet(isPresented: $store.showSettingsSheet) {
            SettingsSheetView(store: store)
                .frame(width: 560, height: 460)
        }
        .sheet(isPresented: $store.showExportSheet) {
            ExportSheetView(store: store)
                .frame(width: 540, height: 520)
        }
    }

    // MARK: - Apple Single-Canvas Studio (Keynote / Photos IA)

    private var singleCanvasStudio: some View {
        NavigationSplitView {
            keyframeSidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 236, max: 280)
        } detail: {
            stageCanvasView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(store.recipe?.title ?? store.t("动态叙事壁纸", "Dynamic Story Wallpaper"))
                .navigationSubtitle(studioSubtitle)
                .inspector(isPresented: $store.showInspector) {
                    InspectorPanelView(store: store, activeFrame: activeFrame)
                        .inspectorColumnWidth(min: 290, ideal: 330, max: 390)
                }
                .overlay {
                    if store.isBusy {
                        ZStack {
                            Color.black.opacity(0.25)
                                .ignoresSafeArea()
                            VStack(spacing: 12) {
                                ProgressView()
                                    .controlSize(.large)
                                Text(store.busyMessage.isEmpty ? store.t("处理中...", "Working...") : store.busyMessage)
                                    .font(.headline)
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 22)
                            .studioGlassSurface(cornerRadius: 20)
                        }
                    }
                }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.reloadFromDisk()
                    store.showToast(store.t("已同步文件夹最新内容", "Synced latest folder contents"))
                } label: {
                    Label(store.t("刷新", "Reload"), systemImage: "arrow.clockwise")
                }
                .help(store.t("重新读取项目文件夹（同步外部 AI 助手的改动）", "Reload project folder"))

                Button {
                    store.promptOpenProject()
                } label: {
                    Label(store.t("打开", "Open"), systemImage: "folder")
                }
                .help(store.t("打开其他壁纸项目", "Open another project"))

                languageMenu

                Button {
                    store.showSettingsSheet = true
                } label: {
                    Label(store.t("设置", "Settings"), systemImage: "gearshape")
                }
                .help(store.t("配置 API 密钥与界面语言", "API Keys & Language"))

                Button {
                    store.showExportSheet = true
                } label: {
                    Label(store.t("导出壁纸", "Export"), systemImage: "square.and.arrow.up")
                }
                .studioPrimaryButton()
                .help(store.t("合成 macOS 原生动态壁纸 (.heic)", "Export native macOS dynamic wallpaper"))

                Button {
                    withAnimation(.snappy) {
                        store.showInspector.toggle()
                    }
                } label: {
                    Label(store.t("详情栏", "Inspector"), systemImage: "sidebar.trailing")
                }
                .help(store.t("显示或收起右侧编辑栏", "Toggle Inspector"))
            }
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

        return List(selection: $store.selectedFrameID) {
            Section {
                ForEach(Array(frames.enumerated()), id: \.element.id) { idx, kf in
                    sidebarFrameRow(index: idx + 1, kf: kf, driver: driver)
                        .tag(kf.id)
                        .onTapGesture {
                            store.selectFrame(kf)
                        }
                        .contextMenu {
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
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        store.addKeyframe()
                    } label: {
                        Label(store.t("添加一幕", "Add"), systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .studioSecondaryButton()
                    .controlSize(.small)

                    if let ws = store.workspace {
                        Button {
                            store.revealInFinder(path: ws.rootURL.path)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                        .help(store.t("在访达中打开项目文件夹", "Reveal Project Folder"))
                    }
                }

                if store.missingFrameCount > 0 {
                    let hasAnchor = store.frameImages[frames.first?.id ?? ""] != nil || store.recipe?.references?.anchorImage != nil
                    Button {
                        store.generateFrames(anchorOnly: !hasAnchor)
                    } label: {
                        Label(
                            hasAnchor
                                ? store.t("生成剩余 \(store.missingFrameCount) 张画面", "Generate \(store.missingFrameCount) Remaining")
                                : store.t("第 1 步：试画第一张底图", "Step 1: Draw Anchor First"),
                            systemImage: "sparkles"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .studioPrimaryButton()
                    .controlSize(.small)
                    .disabled(store.isBusy)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(store.t("全部画面已就绪", "All moments ready"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                }
            }
            .padding(12)
            .studioGlassSurface(cornerRadius: 14)
            .padding(10)
        }
    }

    private func sidebarFrameRow(index: Int, kf: KeyframeSpec, driver: ScheduleDriver) -> some View {
        let qaStatus = store.qaReport?.frames.first(where: { $0.frameID == kf.id })?.status
        let hasImg = store.frameImages[kf.id] != nil

        return HStack(spacing: 10) {
            ZStack(alignment: .topTrailing) {
                if let thumb = store.frameImages[kf.id] {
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
                            Image(systemName: "photo")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                }

                Circle()
                    .fill(statusColor(qaStatus, hasImage: hasImg))
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(.black.opacity(0.4), lineWidth: 0.8))
                    .padding(4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if driver == .solar {
                        let phase = kf.effectiveSolarPhase
                        Image(systemName: store.solarPhaseIcon(phase))
                            .font(.caption2)
                            .foregroundStyle(.orange)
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
                }
                Text(kf.light.isEmpty ? kf.action : kf.light)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }

    // MARK: - Center: Main 16:9 Stage & Floating Timeline

    private var stageCanvasView: some View {
        let recipe = store.recipe!
        let driver = recipe.schedule.effectiveDriver

        return VStack(spacing: 14) {
            // Main darkroom viewport
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.black.opacity(0.86))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                    )

                if let frame = activeFrame, let nsImg = store.frameImages[frame.id] {
                    Image(nsImage: nsImg)
                        .resizable()
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay {
                            if store.showSafeAreaOverlay {
                                SafeAreaOverlayView(language: store.appLanguage)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(12)
                } else {
                    emptyFrameOnboarding(for: activeFrame, isFirstFrame: activeFrame?.id == recipe.keyframes.first?.id)
                }

                // Floating top HUD (compact & wraps gracefully)
                VStack {
                    HStack(spacing: 10) {
                        Toggle(isOn: $store.showSafeAreaOverlay) {
                            Label(store.t("桌面安全区", "Safe Area"), systemImage: "viewfinder")
                                .font(.callout.weight(.medium))
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)

                        if recipe.mode == .lighting {
                            Divider()
                                .frame(height: 16)

                            Button {
                                store.runQA(autoAlign: false)
                            } label: {
                                Label(store.t("对齐检查", "Check Alignment"), systemImage: "checkmark.shield")
                                    .font(.callout)
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                            .disabled(store.isBusy)

                            Button {
                                store.runQA(autoAlign: true)
                            } label: {
                                Label(store.t("自动校准", "Auto-Align"), systemImage: "wand.and.stars")
                                    .font(.callout)
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                            .disabled(store.isBusy)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .studioGlassCapsule()
                    .shadow(color: .black.opacity(0.24), radius: 14, y: 4)
                    .padding(.top, 16)

                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating Bottom Timeline Deck (adapts cleanly to 24h Clock or Solar Sunrise/Sunset)
            HStack(spacing: 14) {
                Button {
                    store.toggleTimelinePlayback()
                } label: {
                    Image(systemName: store.isPlayingTimeline ? "pause.fill" : "play.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 28, height: 22)
                }
                .studioPrimaryButton()
                .help(store.t("6 秒快速预览全天变化", "Preview full day cycle in 6 seconds"))

                let currentTOD = TimeOfDay(minutesSinceMidnight: Int(store.currentMinute.rounded()))
                if driver == .solar {
                    let phase = SolarPhase.inferred(from: currentTOD)
                    HStack(spacing: 6) {
                        Image(systemName: store.solarPhaseIcon(phase))
                            .foregroundStyle(.orange)
                        Text(store.solarPhaseLabel(phase))
                            .font(.system(.headline, design: .rounded))
                    }
                    .frame(minWidth: 96, alignment: .leading)
                } else {
                    Text(currentTOD.formatted)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 72, alignment: .leading)
                }

                Slider(value: $store.currentMinute, in: 0...1439) { _ in
                    if let active = store.activeKeyframeAtCurrentTime {
                        store.selectedFrameID = active.id
                    }
                }

                Text(driver == .solar ? store.t("随太阳轨迹", "Solar Arc") : store.t("24 小时", "24h Clock"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.quaternary.opacity(0.6), in: Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .studioGlassSurface(cornerRadius: 18)
        }
        .padding(16)
    }

    private func emptyFrameOnboarding(for frame: KeyframeSpec?, isFirstFrame: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: isFirstFrame ? "sparkles.rectangle.stack" : "photo.badge.plus")
                .font(.system(size: 46))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)

            VStack(spacing: 6) {
                Text(isFirstFrame
                     ? store.t("第 1 步：先确定第一张底图", "Step 1: Create Your First Anchor Image")
                     : store.t("这一幕还没有画面", "This Moment Needs an Image"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)

                Text(isFirstFrame
                     ? store.t("先试画 1 张底图（或直接导入你自己的照片），确认风格和桌面留白满意后，再一键生成剩余画面。", "Generate 1 anchor frame (or import your own photo) to confirm style and safe areas before generating the rest.")
                     : store.t("你可以用 AI 按左侧设定的光线与剧情画出这一张，或直接导入本机照片。", "Generate this moment with AI or import a local photo."))
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if let id = frame?.id {
                HStack(spacing: 12) {
                    Button {
                        store.generateFrames(targetFrameID: isFirstFrame ? nil : id, anchorOnly: isFirstFrame)
                    } label: {
                        Label(
                            isFirstFrame ? store.t("AI 试画第一张底图", "Draw Anchor with AI") : store.t("AI 画出这一张", "Draw This Moment"),
                            systemImage: "sparkles"
                        )
                    }
                    .studioPrimaryButton()
                    .controlSize(.large)
                    .disabled(store.isBusy)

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
                    Color.accentColor.opacity(0.10),
                    Color.clear,
                    Color.indigo.opacity(0.08),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 30) {
                HStack {
                    Spacer()
                    languageMenu
                        .studioSecondaryButton()
                }
                .padding(.horizontal, 12)

                Spacer(minLength: 0)

                VStack(spacing: 10) {
                    Image(systemName: "sun.and.horizon.fill")
                        .font(.system(size: 54))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.tint)
                    Text(store.t("动态叙事壁纸", "Dynamic Story Wallpaper"))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                    Text(store.t(
                        "轻松创作属于自己的 macOS 原生动态壁纸 · 零后台耗电 · 支持日出日落与 24 小时剧情",
                        "Create native zero-battery-drain macOS dynamic wallpapers — from sunrise-to-sunset lighting to 24-hour story strips"
                    ))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 580)
                }

                HStack(spacing: 16) {
                    welcomeCard(
                        title: store.t("光影渐变壁纸", "Smooth Lighting Wallpaper"),
                        subtitle: store.t(
                            "4~8 张关键光影图自动补出丝滑过渡，支持跟随本地日出日落变化，适合风景、窗景与自己的照片。",
                            "4–8 lighting keyframes smoothly interpolated across the day or real local sunrise & sunset."
                        ),
                        icon: "sun.max.fill",
                        tint: .orange
                    ) {
                        store.promptCreateNewProject(mode: .lighting, driver: .solar)
                    }

                    welcomeCard(
                        title: store.t("24 小时连环画壁纸", "24-Hour Story Wallpaper"),
                        subtitle: store.t(
                            "按时间点准时切换不同剧情画面，杜绝角色重影，把小猫、书房或奇幻故事搬上桌面。",
                            "Independent story panels that switch cleanly on schedule with zero character ghosting."
                        ),
                        icon: "book.pages.fill",
                        tint: .indigo
                    ) {
                        store.promptCreateNewProject(mode: .comic, driver: .time)
                    }

                    welcomeCard(
                        title: store.t("打开已有项目", "Open Existing Project"),
                        subtitle: store.t(
                            "打开任意壁纸项目文件夹（包括 AI 助手帮你做好初稿的目录），直接预览微调并导出。",
                            "Open any existing wallpaper folder — including projects drafted by your AI agent."
                        ),
                        icon: "folder.fill",
                        tint: .blue
                    ) {
                        store.promptOpenProject()
                    }
                }
                .frame(maxWidth: 880)

                Button {
                    store.showSettingsSheet = true
                } label: {
                    Label(store.t("配置自己的 API 密钥（仅存本机钥匙串）", "Set Up Your API Keys (Local Keychain)"), systemImage: "key.fill")
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
                .studioSecondaryButton()
                .controlSize(.large)

                Spacer(minLength: 0)
            }
            .padding(28)
        }
    }

    // MARK: - Shared UI Helpers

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
            .padding(.bottom, 18)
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
            .padding(.bottom, 18)
        }
    }

    private var languageMenu: some View {
        Menu {
            ForEach(AppLanguage.allCases) { lang in
                Button {
                    store.appLanguage = lang
                } label: {
                    if store.appLanguage == lang {
                        Label(lang.displayTitle(in: store.appLanguage), systemImage: "checkmark")
                    } else {
                        Text(lang.displayTitle(in: store.appLanguage))
                    }
                }
            }
        } label: {
            Label(store.appLanguage.isChinese ? "中/EN" : "EN/中", systemImage: "globe")
        }
        .help(store.t("切换界面语言", "Switch UI Language"))
    }

    private func welcomeCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 162, alignment: .topLeading)
            .padding(18)
            .studioGlassSurface(cornerRadius: 20, interactive: true)
        }
        .buttonStyle(.plain)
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
                    .fill(Color.red.opacity(0.20))
                    .frame(width: w, height: menuH)

                Rectangle()
                    .fill(Color.red.opacity(0.40))
                    .frame(width: notchW, height: notchH)
                    .offset(x: (w - notchW) / 2.0, y: 0)

                Rectangle()
                    .fill(Color.orange.opacity(0.20))
                    .frame(width: w, height: dockH)
                    .offset(x: 0, y: h - dockH)

                Rectangle()
                    .fill(Color.cyan.opacity(0.13))
                    .frame(width: iconW, height: max(0, h - menuH - dockH))
                    .offset(x: w - iconW, y: menuH)

                Rectangle()
                    .stroke(Color.green.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: max(0, w - cropInset * 2), height: h)
                    .offset(x: cropInset, y: 0)

                Rectangle()
                    .stroke(Color.white.opacity(0.65), lineWidth: 1)
                    .frame(width: max(0, w - cropInset - max(cropInset, iconW)), height: max(0, h - menuH - dockH))
                    .offset(x: cropInset, y: menuH)

                Text(language.t("顶部菜单栏 / 刘海区", "Menu Bar / Notch"))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.58), in: Capsule())
                    .foregroundStyle(.white)
                    .offset(x: cropInset + 8, y: menuH + 6)

                Text(language.t("底部程序坞留白区", "Dock Safe Margin"))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.58), in: Capsule())
                    .foregroundStyle(.white)
                    .offset(x: cropInset + 8, y: h - dockH - 26)
            }
        }
        .allowsHitTesting(false)
    }
}
