import AppKit
import DynamicStoryCore
import Foundation
import Observation

enum InspectorTab: String, CaseIterable, Identifiable, Hashable {
    case frame
    case project

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .frame: return lang.t("这一张", "This Frame")
        case .project: return lang.t("整套壁纸", "Wallpaper")
        }
    }
}

@MainActor
@Observable
final class WorkspaceStore {
    var appLanguage: AppLanguage = AppLanguage.loadSaved() {
        didSet { appLanguage.save() }
    }

    var workspace: ProjectWorkspace?
    var recipe: Recipe?
    var selectedFrameID: String?
    var inspectorTab: InspectorTab = .frame
    var showInspector: Bool = true
    var showExportSheet: Bool = false
    var showSettingsSheet: Bool = false

    // Preview & 24h / solar scrubber state
    var currentMinute: Double = 13.5 * 60.0
    var showSafeAreaOverlay: Bool = true
    var isPlayingTimeline: Bool = false

    // Cached images, QA, validation, export
    var frameImages: [String: NSImage] = [:]
    var historyByFrame: [String: [HistoryVersion]] = [:]
    var validationReport: ValidationReport?
    var qaReport: QAReport?
    var lastPackResult: PackResult?
    var credentialStatuses: [CredentialStatus] = []

    // UI feedback & busy state
    var isBusy: Bool = false
    var busyMessage: String = ""
    var statusBanner: String?
    var errorMessage: String?

    private var playbackTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private let keychainStore = KeychainCredentialStore()

    init() {
        refreshCredentialStatuses()
        autoOpenCommandLineProjectIfProvided()
    }

    // MARK: - Human-Friendly Copy Helpers

    func t(_ zh: String, _ en: String) -> String {
        appLanguage.t(zh, en)
    }

    func modeLabel(_ mode: WallpaperMode) -> String {
        switch mode {
        case .lighting: return t("平滑光影渐变", "Smooth Lighting")
        case .comic: return t("定时切换画面", "Story Panels")
        }
    }

    func driverLabel(_ driver: ScheduleDriver) -> String {
        switch driver {
        case .time: return t("按 24 小时", "24-Hour Clock")
        case .solar: return t("随日出日落", "Sunrise & Sunset")
        }
    }

    func solarPhaseLabel(_ phase: SolarPhase) -> String {
        switch phase {
        case .dawn:      return t("拂晓微光", "Dawn")
        case .sunrise:   return t("日出时分", "Sunrise")
        case .morning:   return t("明朗上午", "Morning")
        case .noon:      return t("正午日光", "Noon")
        case .afternoon: return t("温暖午后", "Afternoon")
        case .sunset:    return t("黄昏日落", "Sunset")
        case .dusk:      return t("蓝调暮色", "Dusk")
        case .night:     return t("静谧深夜", "Night")
        }
    }

    func solarPhaseIcon(_ phase: SolarPhase) -> String {
        switch phase {
        case .dawn:      return "sun.horizon"
        case .sunrise:   return "sunrise.fill"
        case .morning:   return "sun.min.fill"
        case .noon:      return "sun.max.fill"
        case .afternoon: return "sun.haze.fill"
        case .sunset:    return "sunset.fill"
        case .dusk:      return "moon.haze.fill"
        case .night:     return "moon.stars.fill"
        }
    }

    func qaStatusLabel(_ status: QAStatus) -> String {
        switch status {
        case .passed: return t("对齐完美", "Aligned")
        case .autoAligned: return t("已自动校准", "Auto-Aligned")
        case .needsAutoAlign: return t("轻微偏移", "Slightly Shifted")
        case .rejected: return t("建议重画", "Needs Redraw")
        case .missing: return t("等待画面", "Missing")
        }
    }

    func humanQASummary(_ qa: FrameQAResult) -> String {
        if qa.frameID == qaReport?.anchorFrameID {
            return t("基准底图，其余画面会以它的构图为准保持对齐。", "Reference anchor frame for keeping the scene aligned.")
        }
        switch qa.status {
        case .passed:
            return t(
                String(format: "构图严丝合缝（几乎零偏移，匹配度 %.0f%%），过渡不会重影。", qa.edgeSimilarity * 100),
                String(format: "Perfectly aligned (%.0f%% match) for ghost-free transitions.", qa.edgeSimilarity * 100)
            )
        case .autoAligned:
            return t(
                String(format: "已自动校准 %.1f 像素的微小偏移，原图已备份在历史版本中。", qa.offsetMagnitude),
                String(format: "Automatically corrected a %.1f px shift; original backed up in History.", qa.offsetMagnitude)
            )
        case .needsAutoAlign:
            return t(
                String(format: "画面轻微偏移了 %.1f 像素，点「自动校准」即可一键修齐。", qa.offsetMagnitude),
                String(format: "Shifted by %.1f px. Click Auto-Align to fix automatically.", qa.offsetMagnitude)
            )
        case .rejected:
            return t("构图变化较大，过渡可能会出现重影，建议重新生成这一张。", "Composition drifted too much and may cause ghosting. Redrawing this frame is recommended.")
        case .missing:
            return t("这张画面还没有图片。", "No image has been added for this moment yet.")
        }
    }

    func credentialDisplayName(_ account: CredentialAccount) -> String {
        switch account {
        case .gemini: return t("Gemini 生图密钥", "Gemini Image API Key")
        case .storyteller: return t("AI 编剧密钥（可选）", "Storyteller LLM Key (Optional)")
        case .openai: return t("OpenAI 密钥（预留）", "OpenAI Key (Optional)")
        }
    }

    func showToast(_ message: String) {
        statusBanner = message
        errorMessage = nil
        bannerDismissTask?.cancel()
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    private func autoOpenCommandLineProjectIfProvided() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--open"), idx + 1 < args.count {
            let path = args[idx + 1]
            if let ws = try? ProjectWorkspace.open(at: URL(fileURLWithPath: path)) {
                try? loadWorkspace(ws)
            }
        }
        if let idx = args.firstIndex(of: "--inspector"), idx + 1 < args.count {
            if let tab = InspectorTab(rawValue: args[idx + 1]) {
                inspectorTab = tab
            }
        }
    }

    // MARK: - Workspace Lifecycle

    func promptCreateNewProject(mode: WallpaperMode, driver: ScheduleDriver? = nil) {
        let panel = NSOpenPanel()
        panel.title = t(
            "选择一个文件夹来保存这套「\(modeLabel(mode))」壁纸",
            "Choose a Folder for Your New \(modeLabel(mode)) Wallpaper"
        )
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = t("创建在这里", "Create Here")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let fallback = t("我的动态壁纸", "My Dynamic Wallpaper")
            let title = url.lastPathComponent.isEmpty ? fallback : url.lastPathComponent
            let ws = try ProjectWorkspace.initialize(at: url, title: title, mode: mode, overwrite: false)
            if let driver {
                var loaded = try ws.loadRecipe()
                loaded.schedule.driver = driver
                try ws.saveRecipe(loaded)
            }
            try loadWorkspace(ws)
            inspectorTab = .project
            showToast(t("已创建壁纸项目「\(title)」", "Created wallpaper project '\(title)'"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func promptOpenProject() {
        let panel = NSOpenPanel()
        panel.title = t("打开壁纸项目文件夹", "Open Wallpaper Project Folder")
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = t("打开", "Open")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let ws = try ProjectWorkspace.open(at: url)
            try loadWorkspace(ws)
            showToast(t("已打开「\(recipe?.title ?? ws.rootURL.lastPathComponent)」", "Opened '\(recipe?.title ?? ws.rootURL.lastPathComponent)'"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadWorkspace(_ ws: ProjectWorkspace) throws {
        let loaded = try ws.loadRecipe()
        self.workspace = ws
        self.recipe = loaded
        self.currentMinute = Double(loaded.schedule.lightAppearanceFrame.minutesSinceMidnight)
        self.selectedFrameID = self.activeKeyframeAtCurrentTime?.id ?? loaded.keyframes.first?.id
        self.qaReport = nil
        self.lastPackResult = nil
        reloadFromDisk()
    }

    func reloadFromDisk() {
        guard let ws = workspace, let recipe else { return }
        validationReport = RecipeValidator.validate(recipe, workspace: ws)

        var loadedImages: [String: NSImage] = [:]
        var loadedHistory: [String: [HistoryVersion]] = [:]
        for kf in recipe.keyframes {
            if let url = ws.resolveFrameURL(for: kf.id), let img = NSImage(contentsOf: url) {
                loadedImages[kf.id] = img
            }
            if let versions = try? ws.listHistory(for: kf.id) {
                loadedHistory[kf.id] = versions
            }
        }
        frameImages = loadedImages
        historyByFrame = loadedHistory

        let qaFile = ws.previewsDirectory.appendingPathComponent("qa-report.json")
        if let data = try? Data(contentsOf: qaFile),
           let decoded = try? JSONDecoder().decode(QAReport.self, from: data) {
            qaReport = decoded
        }
    }

    func saveCurrentRecipe() {
        guard let ws = workspace, let recipe else { return }
        do {
            try ws.saveRecipe(recipe)
            validationReport = RecipeValidator.validate(recipe, workspace: ws)
            showToast(t("已保存修改", "Changes saved"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Keyframe Editing

    var sortedKeyframes: [KeyframeSpec] {
        (recipe?.keyframes ?? []).sorted { $0.time < $1.time }
    }

    var missingFrameCount: Int {
        guard let recipe else { return 0 }
        return recipe.keyframes.filter { frameImages[$0.id] == nil }.count
    }

    func selectFrame(_ kf: KeyframeSpec) {
        stopTimelinePlayback()
        selectedFrameID = kf.id
        currentMinute = Double(kf.time.minutesSinceMidnight)
    }

    func addKeyframe() {
        guard var current = recipe else { return }
        var nextNum = current.keyframes.count + 1
        var candidateID = String(format: "k%02d", nextNum)
        let existingIDs = Set(current.keyframes.map(\.id))
        while existingIDs.contains(candidateID) {
            nextNum += 1
            candidateID = String(format: "k%02d", nextNum)
        }
        let lastMinutes = current.keyframes.map(\.time.minutesSinceMidnight).max() ?? 480
        var newMinutes = (lastMinutes + 60) % 1440
        let existingMinutes = Set(current.keyframes.map(\.time.minutesSinceMidnight))
        while existingMinutes.contains(newMinutes) {
            newMinutes = (newMinutes + 30) % 1440
        }
        let newTime = TimeOfDay(minutesSinceMidnight: newMinutes)
        let newFrame = KeyframeSpec(
            id: candidateID,
            time: newTime,
            light: t("自然过渡光线", "Natural transitional lighting"),
            action: t("描述这一刻的画面变化", "Describe what happens in this moment"),
            reference: current.mode == .comic ? .anchorAndPrevious : .anchor,
            solarPhase: SolarPhase.inferred(from: newTime)
        )
        current.keyframes.append(newFrame)
        if current.mode == .comic {
            current.schedule.targetFrameCount = current.keyframes.count
        }
        recipe = current
        selectFrame(newFrame)
        inspectorTab = .frame
        saveCurrentRecipe()
    }

    func deleteKeyframe(id: String) {
        guard var current = recipe, current.keyframes.count > 2,
              let idx = current.keyframes.firstIndex(where: { $0.id == id }) else { return }
        current.keyframes.remove(at: idx)
        if current.mode == .comic {
            current.schedule.targetFrameCount = current.keyframes.count
        }
        recipe = current
        if selectedFrameID == id {
            selectedFrameID = current.keyframes.first?.id
        }
        saveCurrentRecipe()
    }

    // MARK: - Reference & BYO Frame Import

    func importReference(role: ReferenceRole) {
        guard let ws = workspace, var current = recipe else { return }
        let panel = NSOpenPanel()
        panel.title = role == .anchor
            ? t("选择一张照片作为起始底图", "Choose a Photo as Your Starting Anchor")
            : t("选择角色或画风参考图", "Choose a Character or Style Reference")
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try ws.importReferenceImage(from: url, role: role)
            var refs = current.references ?? ReferenceAssetsConfig()
            switch role {
            case .anchor:
                refs.anchorImage = rel
            case .characterSheet:
                if !refs.characterSheets.contains(rel) {
                    refs.characterSheets.append(rel)
                }
            }
            current.references = refs
            recipe = current
            try ws.saveRecipe(current)
            reloadFromDisk()
            showToast(t("已导入参考图片", "Imported reference image"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importFrameImage(for frameID: String) {
        guard let ws = workspace else { return }
        let panel = NSOpenPanel()
        panel.title = t("选择本地图片放入这一幕", "Choose a Local Image for This Moment")
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
            _ = try ws.saveFrameImage(data, for: frameID, fileExtension: ext)
            reloadFromDisk()
            showToast(t("已更新画面（旧版已自动保留在历史记录）", "Updated frame (previous version kept in History)"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restoreHistoryVersion(_ version: HistoryVersion, for frameID: String) {
        guard let ws = workspace else { return }
        do {
            _ = try ws.restoreHistory(version, for: frameID)
            reloadFromDisk()
            showToast(t("已恢复到选中的历史版本", "Restored selected historical version"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Timeline Playback

    var activeKeyframeAtCurrentTime: KeyframeSpec? {
        let sorted = sortedKeyframes
        guard !sorted.isEmpty else { return nil }
        let minute = Int(currentMinute.rounded()) % 1440
        var active = sorted.last!
        for kf in sorted {
            if kf.time.minutesSinceMidnight <= minute {
                active = kf
            } else {
                break
            }
        }
        return active
    }

    func toggleTimelinePlayback() {
        if isPlayingTimeline {
            stopTimelinePlayback()
        } else {
            isPlayingTimeline = true
            playbackTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self, self.isPlayingTimeline else { break }
                    self.currentMinute = (self.currentMinute + 12.0).truncatingRemainder(dividingBy: 1440.0)
                    if let active = self.activeKeyframeAtCurrentTime {
                        self.selectedFrameID = active.id
                    }
                }
            }
        }
    }

    func stopTimelinePlayback() {
        isPlayingTimeline = false
        playbackTask?.cancel()
        playbackTask = nil
    }

    // MARK: - Async Core Operations

    func runStoryboardGeneration(idea: String, frameCount: Int) {
        guard let ws = workspace, let current = recipe else { return }
        saveCurrentRecipe()
        isBusy = true
        busyMessage = t("AI 正在构思全天分镜...", "Drafting your 24-hour storyboard...")
        errorMessage = nil

        Task {
            do {
                let apiKey = try CredentialResolver(store: keychainStore).resolve(for: .storyteller)
                let cfg = current.providers?.storyteller ?? StorytellerConfig()
                let provider = OpenAICompatibleStoryteller(apiKey: apiKey, baseURL: cfg.baseURL, model: cfg.model)
                var draft = try await provider.generateRecipeDraft(StoryboardRequest(
                    idea: idea,
                    mode: current.mode,
                    frameCount: frameCount,
                    nightStart: current.schedule.nightRange.start,
                    nightEnd: current.schedule.nightRange.end
                ))
                draft.schedule.driver = current.schedule.driver
                draft.providers = current.providers
                draft.references = current.references
                try ws.saveRecipe(draft)
                self.recipe = draft
                self.selectedFrameID = draft.keyframes.first?.id
                self.reloadFromDisk()
                self.showToast(self.t("已生成 \(draft.keyframes.count) 幕分镜方案", "Drafted \(draft.keyframes.count) storyboard scenes"))
            } catch {
                self.errorMessage = error.localizedDescription
            }
            self.isBusy = false
            self.busyMessage = ""
        }
    }

    func generateFrames(targetFrameID: String? = nil, anchorOnly: Bool = false) {
        guard let ws = workspace, let current = recipe else { return }
        saveCurrentRecipe()
        isBusy = true
        busyMessage = anchorOnly
            ? t("正在试画第一张底图...", "Generating your first anchor image...")
            : (targetFrameID != nil ? t("正在重画这一张...", "Redrawing this frame...") : t("正在生成全套画面...", "Generating wallpaper frames..."))
        errorMessage = nil

        Task {
            do {
                let apiKey = try CredentialResolver(store: keychainStore).resolve(for: .gemini)
                let imgCfg = current.providers?.imageProvider ?? ImageProviderConfig()
                let provider = GeminiImageProvider(
                    apiKey: apiKey,
                    model: imgCfg.model,
                    apiStyle: imgCfg.apiStyle,
                    baseURL: imgCfg.baseURL ?? GeminiImageProvider.defaultBaseURL
                )
                let records = try await GenerationOrchestrator.generate(
                    workspace: ws,
                    provider: provider,
                    targetFrameID: targetFrameID,
                    anchorOnly: anchorOnly
                ) { cur, total, _ in
                    Task { @MainActor in
                        self.busyMessage = self.t(
                            "正在绘制第 \(cur) / \(total) 张画面...",
                            "Drawing frame \(cur) of \(total)..."
                        )
                    }
                }
                self.reloadFromDisk()
                self.showToast(self.t("已完成 \(records.count) 张画面生成", "Generated \(records.count) frame(s)"))
            } catch {
                self.errorMessage = error.localizedDescription
            }
            self.isBusy = false
            self.busyMessage = ""
        }
    }

    func runQA(autoAlign: Bool) {
        guard let ws = workspace else { return }
        saveCurrentRecipe()
        isBusy = true
        busyMessage = autoAlign
            ? t("正在检查并自动对齐微小偏移...", "Checking & auto-aligning frames...")
            : t("正在检查画面是否对齐...", "Checking frame alignment...")
        errorMessage = nil

        Task.detached { [ws] in
            do {
                let report = try AlignmentQAEngine.evaluate(workspace: ws, autoAlign: autoAlign)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                if let data = try? encoder.encode(report) {
                    try? data.write(to: ws.previewsDirectory.appendingPathComponent("qa-report.json"), options: .atomic)
                }
                await MainActor.run {
                    self.qaReport = report
                    self.reloadFromDisk()
                    if report.passed {
                        self.showToast(self.t("全部 \(report.frames.count) 张画面检查通过，可以放心导出", "All \(report.frames.count) frames look great and ready to export"))
                    } else {
                        self.showToast(self.t(
                            "检查发现：\(report.needsAutoAlignCount) 张可自动对齐，\(report.rejectedCount) 张建议重画，\(report.missingCount) 张未生成",
                            "Found: \(report.needsAutoAlignCount) auto-alignable, \(report.rejectedCount) need redraw, \(report.missingCount) missing"
                        ))
                    }
                    self.isBusy = false
                    self.busyMessage = ""
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isBusy = false
                    self.busyMessage = ""
                }
            }
        }
    }

    func packHEIC(autoAlign: Bool) {
        guard let ws = workspace else { return }
        saveCurrentRecipe()
        isBusy = true
        busyMessage = t("正在合成 macOS 原生动态壁纸...", "Building native macOS dynamic wallpaper...")
        errorMessage = nil

        Task.detached { [ws] in
            do {
                let result = try HEICPacker.pack(
                    workspace: ws,
                    autoAlign: autoAlign
                ) { cur, total, _ in
                    Task { @MainActor in
                        self.busyMessage = self.t(
                            "正在合成第 \(cur) / \(total) 帧...",
                            "Encoding frame \(cur) of \(total)..."
                        )
                    }
                }
                await MainActor.run {
                    self.lastPackResult = result
                    let mb = Double(result.fileSizeBytes) / (1024.0 * 1024.0)
                    let filename = URL(fileURLWithPath: result.outputPath).lastPathComponent
                    self.showToast(self.t(
                        String(format: "动态壁纸已导出：%@（%.1f MB）", filename, mb),
                        String(format: "Exported %@ (%.1f MB)", filename, mb)
                    ))
                    self.isBusy = false
                    self.busyMessage = ""
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isBusy = false
                    self.busyMessage = ""
                }
            }
        }
    }

    func exportCleanRecipe() {
        guard let recipe else { return }
        let panel = NSSavePanel()
        panel.title = t("导出可分享的纯文字配方（不含图片和密钥）", "Export Shareable Recipe (No Images, No API Keys)")
        panel.nameFieldStringValue = "\(ProjectWorkspace.sanitizeFilename(recipe.title, fallback: "recipe")).json"
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var data = try encoder.encode(recipe.exportSanitized())
            data.append(0x0A)
            try data.write(to: url, options: .atomic)
            showToast(t("已导出分享配方：\(url.lastPathComponent)", "Exported shareable recipe: \(url.lastPathComponent)"))
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: - Keychain Credentials

    func refreshCredentialStatuses() {
        credentialStatuses = CredentialResolver(store: keychainStore).allStatuses()
    }

    func saveKeychainSecret(_ secret: String, for account: CredentialAccount) {
        do {
            try keychainStore.setSecret(secret, for: account)
            refreshCredentialStatuses()
            showToast(t("已安全保存至本机钥匙串", "Saved securely to macOS Keychain"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteKeychainSecret(for account: CredentialAccount) {
        do {
            try keychainStore.deleteSecret(for: account)
            refreshCredentialStatuses()
            showToast(t("已从本机钥匙串清除密钥", "Removed key from macOS Keychain"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
