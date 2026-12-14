import AppKit
import DynamicStoryCore
import Foundation
import ImageIO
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

enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case storyteller
    case image

    var id: String { rawValue }
}

struct RecentProject: Codable, Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let title: String
    let mode: WallpaperMode
    let driver: ScheduleDriver
    let lastOpenedAt: Date
}

@MainActor
@Observable
final class WorkspaceStore {
    private static let recentProjectsKey = "dsw.recentProjects.v1"
    private static let safeAreaDefaultKey = "dsw.showSafeAreaOverlay"
    private static let playbackDurationKey = "dsw.playbackDurationSeconds"
    private static let storytellerPresetKey = "dsw.storyteller.preset"
    private static let storytellerBaseURLKey = "dsw.storyteller.baseURL"
    private static let storytellerModelKey = "dsw.storyteller.model"
    private static let imagePresetKey = "dsw.image.preset"
    private static let imageBaseURLKey = "dsw.image.baseURL"
    private static let imageModelKey = "dsw.image.model"
    private static let imageGeminiStyleKey = "dsw.image.geminiStyle"

    var appLanguage: AppLanguage = AppLanguage.loadSaved() {
        didSet { appLanguage.save() }
    }

    // Global Storyteller (Director LLM) & Image Provider Preferences
    var storytellerPreset: StorytellerPreset = {
        let raw = UserDefaults.standard.string(forKey: WorkspaceStore.storytellerPresetKey) ?? ""
        return StorytellerPreset(rawValue: raw) ?? .gemini
    }() {
        didSet { UserDefaults.standard.set(storytellerPreset.rawValue, forKey: Self.storytellerPresetKey) }
    }

    var storytellerBaseURL: String = {
        UserDefaults.standard.string(forKey: WorkspaceStore.storytellerBaseURLKey)
            ?? StorytellerPreset.gemini.defaultBaseURL
    }() {
        didSet { UserDefaults.standard.set(storytellerBaseURL, forKey: Self.storytellerBaseURLKey) }
    }

    var storytellerModel: String = {
        UserDefaults.standard.string(forKey: WorkspaceStore.storytellerModelKey)
            ?? StorytellerPreset.gemini.defaultModel
    }() {
        didSet { UserDefaults.standard.set(storytellerModel, forKey: Self.storytellerModelKey) }
    }

    var imagePreset: ImageProviderPreset = {
        let raw = UserDefaults.standard.string(forKey: WorkspaceStore.imagePresetKey) ?? ""
        return ImageProviderPreset(rawValue: raw) ?? .gemini
    }() {
        didSet { UserDefaults.standard.set(imagePreset.rawValue, forKey: Self.imagePresetKey) }
    }

    var imageBaseURL: String = {
        UserDefaults.standard.string(forKey: WorkspaceStore.imageBaseURLKey)
            ?? ImageProviderPreset.gemini.defaultBaseURL
    }() {
        didSet { UserDefaults.standard.set(imageBaseURL, forKey: Self.imageBaseURLKey) }
    }

    var imageModel: String = {
        UserDefaults.standard.string(forKey: WorkspaceStore.imageModelKey)
            ?? ImageProviderPreset.gemini.defaultModel
    }() {
        didSet { UserDefaults.standard.set(imageModel, forKey: Self.imageModelKey) }
    }

    var imageGeminiAPIStyle: GeminiAPIStyle = {
        let raw = UserDefaults.standard.string(forKey: WorkspaceStore.imageGeminiStyleKey) ?? ""
        return GeminiAPIStyle(rawValue: raw) ?? .interactions
    }() {
        didSet { UserDefaults.standard.set(imageGeminiAPIStyle.rawValue, forKey: Self.imageGeminiStyleKey) }
    }

    var workspace: ProjectWorkspace?
    var recipe: Recipe?
    var selectedFrameID: String?
    var inspectorTab: InspectorTab = .frame
    var selectedSettingsTab: SettingsTab = .general
    var showInspector: Bool = true
    var creationSession: CreationSession?
    var generationReview: GenerationReview?
    var showContinuityReview = false
    var reviewAfterDismiss: String?
    private var generationID: UUID?
    var showExportSheet: Bool = false
    var showConfirmLeaveWhileGenerating: Bool = false
    var hasUnsavedChanges: Bool = false
    var pendingAutoOpenSettings: Bool = false

    // Preview & 24h / solar scrubber state
    var currentMinute: Double = 13.5 * 60.0
    var showSafeAreaOverlay: Bool = {
        if UserDefaults.standard.object(forKey: WorkspaceStore.safeAreaDefaultKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: WorkspaceStore.safeAreaDefaultKey)
    }() {
        didSet { UserDefaults.standard.set(showSafeAreaOverlay, forKey: Self.safeAreaDefaultKey) }
    }
    var playbackDurationSeconds: Double = {
        let saved = UserDefaults.standard.double(forKey: WorkspaceStore.playbackDurationKey)
        return saved >= 4.0 ? saved : 8.0
    }() {
        didSet { UserDefaults.standard.set(playbackDurationSeconds, forKey: Self.playbackDurationKey) }
    }
    var isPlayingTimeline: Bool = false

    // Cached images, fast thumbnails, dimensions, QA, validation, export, recent projects
    var frameImages: [String: NSImage] = [:]
    var frameThumbnails: [String: NSImage] = [:]
    var frameDimensions: [String: (width: Int, height: Int)] = [:]
    var historyByFrame: [String: [HistoryVersion]] = [:]
    var historyThumbnails: [URL: NSImage] = [:]
    var recentProjects: [RecentProject] = []
    var recentProjectThumbnails: [String: NSImage] = [:]
    var validationReport: ValidationReport?
    var qaReport: QAReport?
    var lastPackResult: PackResult?
    var credentialStatuses: [CredentialStatus] = []
    var credentialVerifications: [CredentialAccount: CredentialVerificationResult] = [:]
    var availableModelsByAccount: [CredentialAccount: [ProviderModelOption]] = [:]
    var verifyingAccounts: Set<CredentialAccount> = []

    // UI feedback, busy state, and non-blocking generation progress
    var isBusy: Bool = false
    var busyMessage: String = ""
    var activeGenerationFrameID: String?
    var queuedGenerationFrameIDs: Set<String> = []
    var generationCompletedCount: Int = 0
    var generationTotalCount: Int = 0
    var isGeneratingFrames: Bool = false
    var statusBanner: String?
    var errorMessage: String?
    var settingsStatusMessage: String?
    var settingsStatusIsError: Bool = false

    private var playbackTask: Task<Void, Never>?
    private var generationTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private var settingsBannerDismissTask: Task<Void, Never>?
    private var autoSaveTask: Task<Void, Never>?
    private let keychainStore = KeychainCredentialStore()

    init() {
        loadRecentProjects()
        loadCachedAvailableModels()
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
        case .storyteller: return t("编剧大模型密钥", "Storyteller LLM Key")
        case .openai: return t("OpenAI 图像密钥", "OpenAI Images API Key")
        case .customImage: return t("自定义生图接口密钥", "Custom Image API Key")
        }
    }

    func applyStorytellerPreset(_ preset: StorytellerPreset) {
        storytellerPreset = preset
        if preset != .other {
            storytellerBaseURL = preset.defaultBaseURL
            storytellerModel = preset.defaultModel
        }
        credentialVerifications.removeValue(forKey: .storyteller)
        availableModelsByAccount.removeValue(forKey: .storyteller)
        persistCachedAvailableModels()
        if credentialStatuses.first(where: { $0.account == .storyteller })?.configured == true {
            verifyCredential(for: .storyteller, announceToast: false)
        }
    }

    func applyImagePreset(_ preset: ImageProviderPreset) {
        imagePreset = preset
        if preset != .other {
            imageBaseURL = preset.defaultBaseURL
            imageModel = preset.defaultModel
        }
        let account = preset.credentialAccount
        credentialVerifications.removeValue(forKey: account)
        if credentialStatuses.first(where: { $0.account == account })?.configured == true {
            verifyCredential(for: account, announceToast: false)
        }
    }

    /// Returns available Storyteller models (live-fetched from the API when verified, or curated fallback presets).
    func storytellerModelChoices() -> (models: [ProviderModelOption], isLive: Bool) {
        if let live = availableModelsByAccount[.storyteller], !live.isEmpty {
            return (live, true)
        }
        // If Storyteller uses Gemini and user hasn't added a separate storyteller key, reuse Gemini's live chat models.
        if storytellerPreset == .gemini,
           let geminiLive = availableModelsByAccount[.gemini], !geminiLive.isEmpty {
            let chatModels = geminiLive.filter { !$0.isImageCapable }
            if !chatModels.isEmpty {
                return (chatModels, true)
            }
        }
        return (storytellerPreset.fallbackModelOptions, false)
    }

    /// Returns available Image Generation models (live-fetched from the API when verified, or curated fallback presets).
    func imageModelChoices() -> (models: [ProviderModelOption], isLive: Bool) {
        let account = imagePreset.credentialAccount
        if let live = availableModelsByAccount[account], !live.isEmpty {
            return (live, true)
        }
        return (imagePreset.fallbackModelOptions, false)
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
        if let idx = args.firstIndex(of: "--minute"), idx + 1 < args.count,
           let minute = Double(args[idx + 1]) {
            scrub(to: minute)
        }
        if let idx = args.firstIndex(of: "--settings-tab"), idx + 1 < args.count,
           let tab = SettingsTab(rawValue: args[idx + 1]) {
            selectedSettingsTab = tab
        }
        if args.contains("--open-settings") {
            pendingAutoOpenSettings = true
        }
    }

    // MARK: - Recent Projects

    private func loadRecentProjects() {
        guard let data = UserDefaults.standard.data(forKey: Self.recentProjectsKey),
              let decoded = try? JSONDecoder().decode([RecentProject].self, from: data) else {
            recentProjects = []
            return
        }
        let valid = decoded.filter { item in
            let dir = URL(fileURLWithPath: item.path)
            return FileManager.default.fileExists(atPath: dir.appendingPathComponent("project.json").path)
        }
        recentProjects = valid
        refreshRecentProjectThumbnails()
    }

    private func recordRecentProject(workspace ws: ProjectWorkspace, recipe: Recipe) {
        let entry = RecentProject(
            path: ws.rootURL.standardizedFileURL.path,
            title: recipe.title,
            mode: recipe.mode,
            driver: recipe.schedule.effectiveDriver,
            lastOpenedAt: Date()
        )
        var list = recentProjects.filter { $0.path != entry.path }
        list.insert(entry, at: 0)
        if list.count > 8 {
            list = Array(list.prefix(8))
        }
        recentProjects = list
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: Self.recentProjectsKey)
        }
        refreshRecentProjectThumbnails()
    }

    func requestReturnHome() {
        guard workspace != nil else { return }
        if isGeneratingFrames {
            showConfirmLeaveWhileGenerating = true
        } else {
            returnToHome(forceStopGeneration: false)
        }
    }

    func returnToHome(forceStopGeneration: Bool = false) {
        if forceStopGeneration {
            cancelGeneration()
        }
        stopTimelinePlayback()
        autoSaveTask?.cancel()
        if let ws = workspace, let currentRecipe = recipe {
            saveCurrentRecipe(silent: true)
            let normalizedPath = ws.rootURL.standardizedFileURL.path
            recentProjectThumbnails.removeValue(forKey: normalizedPath)
            recordRecentProject(workspace: ws, recipe: currentRecipe)
        }
        workspace = nil
        recipe = nil
        selectedFrameID = nil
        hasUnsavedChanges = false
        showExportSheet = false
        showConfirmLeaveWhileGenerating = false
        qaReport = nil
        validationReport = nil
        lastPackResult = nil
        frameImages = [:]
        frameThumbnails = [:]
        frameDimensions = [:]
        historyByFrame = [:]
        historyThumbnails = [:]
        errorMessage = nil
    }

    func clearRecentProjects() {
        recentProjects = []
        recentProjectThumbnails = [:]
        UserDefaults.standard.removeObject(forKey: Self.recentProjectsKey)
    }

    private func refreshRecentProjectThumbnails() {
        var thumbs: [String: NSImage] = recentProjectThumbnails
        for item in recentProjects where thumbs[item.path] == nil {
            if let ws = try? ProjectWorkspace.open(at: URL(fileURLWithPath: item.path)),
               let r = try? ws.loadRecipe() {
                let sorted = r.keyframes.sorted { $0.time < $1.time }
                let preferred = sorted.min(by: {
                    abs($0.time.minutesSinceMidnight - r.schedule.lightAppearanceFrame.minutesSinceMidnight)
                        < abs($1.time.minutesSinceMidnight - r.schedule.lightAppearanceFrame.minutesSinceMidnight)
                }) ?? sorted.first
                if let id = preferred?.id,
                   let imgURL = ws.resolveFrameURL(for: id),
                   let thumb = Self.makeFastThumbnail(at: imgURL, maxPixelSize: 320) {
                    thumbs[item.path] = thumb
                }
            }
        }
        recentProjectThumbnails = thumbs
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
        openProject(at: url)
    }

    func openProject(at url: URL) {
        do {
            let ws = try ProjectWorkspace.open(at: url)
            try loadWorkspace(ws)
            showToast(t("已打开「\(recipe?.title ?? ws.rootURL.lastPathComponent)」", "Opened '\(recipe?.title ?? ws.rootURL.lastPathComponent)'"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadWorkspace(_ ws: ProjectWorkspace) throws {
        stopTimelinePlayback()
        autoSaveTask?.cancel()
        let loaded = try ws.loadRecipe()
        self.workspace = ws
        self.recipe = loaded
        self.hasUnsavedChanges = false
        self.currentMinute = Double(loaded.schedule.lightAppearanceFrame.minutesSinceMidnight)
        self.selectedFrameID = self.currentCanvasSample?.activeFrameID ?? loaded.keyframes.first?.id
        self.qaReport = nil
        self.lastPackResult = nil
        reloadFromDisk()
        recordRecentProject(workspace: ws, recipe: loaded)
    }

    func reloadFromDisk(forceRecipeReload: Bool = false) {
        guard let ws = workspace else { return }
        lastPackResult = nil
        if forceRecipeReload {
            autoSaveTask?.cancel()
            hasUnsavedChanges = false
        }
        if let diskRecipe = try? ws.loadRecipe(), forceRecipeReload || !hasUnsavedChanges {
            recipe = diskRecipe
        }
        guard let recipe else { return }
        validationReport = RecipeValidator.validate(recipe, workspace: ws)

        var loadedImages: [String: NSImage] = [:]
        var loadedThumbs: [String: NSImage] = [:]
        var loadedDims: [String: (width: Int, height: Int)] = [:]
        var loadedHistory: [String: [HistoryVersion]] = [:]
        var loadedHistoryThumbs: [URL: NSImage] = [:]

        for kf in recipe.keyframes {
            if let url = ws.resolveFrameURL(for: kf.id) {
                // Pre-decode Retina-crisp 2560px stage preview for locked 120Hz scrubbing & 4x lower RAM
                // (HEICPacker & AlignmentQAEngine always read the full-resolution originals directly from disk).
                if let stageImg = Self.makeFastThumbnail(at: url, maxPixelSize: 2560) ?? NSImage(contentsOf: url) {
                    loadedImages[kf.id] = stageImg
                }
                if let thumb = Self.makeFastThumbnail(at: url, maxPixelSize: 280) {
                    loadedThumbs[kf.id] = thumb
                }
                if let dims = Self.readPixelDimensions(at: url) {
                    loadedDims[kf.id] = dims
                }
            }
            if let versions = try? ws.listHistory(for: kf.id) {
                loadedHistory[kf.id] = versions
                for version in versions.prefix(12) {
                    if let thumb = Self.makeFastThumbnail(at: version.url, maxPixelSize: 200) {
                        loadedHistoryThumbs[version.url] = thumb
                    }
                }
            }
        }
        frameImages = loadedImages
        frameThumbnails = loadedThumbs
        frameDimensions = loadedDims
        historyByFrame = loadedHistory
        historyThumbnails = loadedHistoryThumbs

        let qaFile = ws.previewsDirectory.appendingPathComponent("qa-report.json")
        if let data = try? Data(contentsOf: qaFile),
           let decoded = try? JSONDecoder().decode(QAReport.self, from: data) {
            qaReport = decoded
        }
    }

    /// Marks the in-memory recipe as modified and schedules a quiet debounced auto-save
    /// so user edits persist smoothly and stay synced with `dsw` CLI.
    func markRecipeDirty() {
        lastPackResult = nil
        hasUnsavedChanges = true
        autoSaveTask?.cancel()
        autoSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            self.saveCurrentRecipe(silent: true)
        }
    }

    @discardableResult
    func saveCurrentRecipe(silent: Bool = false) -> Bool {
        autoSaveTask?.cancel()
        guard let ws = workspace, let recipe else { return false }
        do {
            try ws.saveRecipe(recipe)
            hasUnsavedChanges = false
            validationReport = RecipeValidator.validate(recipe, workspace: ws)
            recordRecentProject(workspace: ws, recipe: recipe)
            if !silent {
                showToast(t("已保存修改", "Changes saved"))
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Keyframe Editing & Selection

    var sortedKeyframes: [KeyframeSpec] {
        (recipe?.keyframes ?? []).sorted { $0.time < $1.time }
    }

    var missingFrameCount: Int {
        guard let recipe else { return 0 }
        return recipe.keyframes.filter { frameImages[$0.id] == nil }.count
    }

    var currentCanvasSample: TimelineSample? {
        guard let recipe else { return nil }
        return TimelinePlanner.sample(at: currentMinute, in: recipe)
    }

    /// Select a keyframe explicitly from user click / keyboard navigation, jumping the timeline to its exact timestamp.
    func selectFrame(_ kf: KeyframeSpec) {
        stopTimelinePlayback()
        selectedFrameID = kf.id
        currentMinute = Double(kf.time.minutesSinceMidnight)
    }

    /// Steps backward (-1) or forward (+1) through sorted keyframes with wrap-around.
    func stepKeyframe(delta: Int) {
        let frames = sortedKeyframes
        guard !frames.isEmpty else { return }
        let currentIndex = frames.firstIndex(where: { $0.id == selectedFrameID }) ?? 0
        let nextIndex = (currentIndex + delta + frames.count) % frames.count
        selectFrame(frames[nextIndex])
    }

    /// Continuous 120Hz scrubbing entry point — updates preview and active sidebar frame immediately on every drag event.
    func scrub(to minute: Double) {
        if isPlayingTimeline {
            stopTimelinePlayback()
        }
        let clamped = max(0.0, min(1439.99, minute))
        currentMinute = clamped
        if let sample = currentCanvasSample, selectedFrameID != sample.activeFrameID {
            selectedFrameID = sample.activeFrameID
        }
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
            if let first = current.keyframes.sorted(by: { $0.time < $1.time }).first {
                selectFrame(first)
            }
        }
        saveCurrentRecipe()
    }

    // MARK: - Reference & BYO Frame Import (Picker + Drag & Drop)

    func importReference(role: ReferenceRole) {
        guard let ws = workspace, var current = recipe else { return }
        let panel = NSOpenPanel()
        panel.title = role == .anchor
            ? t("选择一张照片作为起始底图", "Choose a Photo as Your Starting Anchor")
            : t("选择角色或画风参考图", "Choose a Character or Style Reference")
        panel.allowedContentTypes = role == .anchor ? [.png, .jpeg, .heic, .webP] : [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let name = role == .anchor ? "anchor-\(UUID().uuidString).\(url.pathExtension)" : "character-\(UUID().uuidString)"
            let rel = try ws.importReferenceImage(from: url, role: role, preferredName: name)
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
            hasUnsavedChanges = false
            reloadFromDisk()
            showToast(t("已导入参考图片", "Imported reference image"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importFrameImage(for frameID: String) {
        let panel = NSOpenPanel()
        panel.title = t("选择本地图片放入这一幕", "Choose a Local Image for This Moment")
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        importFrameImage(from: url, for: frameID)
    }

    func importFrameImage(from url: URL, for frameID: String) {
        guard let ws = workspace else { return }
        let ext = url.pathExtension.lowercased()
        let allowed = Set(["png", "jpg", "jpeg", "heic", "webp", "tiff", "tif"])
        guard allowed.contains(ext) else {
            errorMessage = t("请拖入 PNG、JPG、HEIC 或 WebP 图片文件。", "Please drop a PNG, JPG, HEIC, or WebP image file.")
            return
        }
        do {
            let data = try Data(contentsOf: url)
            _ = try ws.saveFrameImage(data, for: frameID, fileExtension: ext == "jpeg" ? "jpg" : ext)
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

    func deleteHistoryVersion(_ version: HistoryVersion, for frameID: String) {
        do {
            try FileManager.default.removeItem(at: version.url)
            historyThumbnails.removeValue(forKey: version.url)
            reloadFromDisk()
            showToast(t("已删除该历史版本", "Deleted historical version"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeRecentProject(_ project: RecentProject) {
        recentProjects.removeAll { $0.path == project.path }
        recentProjectThumbnails.removeValue(forKey: project.path)
        if let data = try? JSONEncoder().encode(recentProjects) {
            UserDefaults.standard.set(data, forKey: Self.recentProjectsKey)
        }
    }

    // MARK: - Timeline Playback

    var activeKeyframeAtCurrentTime: KeyframeSpec? {
        if let sample = currentCanvasSample,
           let match = sortedKeyframes.first(where: { $0.id == sample.activeFrameID }) {
            return match
        }
        return sortedKeyframes.first
    }

    func toggleTimelinePlayback() {
        if isPlayingTimeline {
            stopTimelinePlayback()
        } else {
            isPlayingTimeline = true
            playbackTask = Task { [weak self] in
                let fps = 60.0
                let tickNanos = UInt64((1.0 / fps) * 1_000_000_000)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: tickNanos)
                    guard let self, self.isPlayingTimeline else { break }
                    let minutesPerTick = 1440.0 / max(2.0, self.playbackDurationSeconds * fps)
                    self.currentMinute = (self.currentMinute + minutesPerTick).truncatingRemainder(dividingBy: 1440.0)
                    if let sample = self.currentCanvasSample, self.selectedFrameID != sample.activeFrameID {
                        self.selectedFrameID = sample.activeFrameID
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

    var canStartCreation: Bool {
        !isBusy && !isGeneratingFrames && !showExportSheet && !showContinuityReview
            && creationSession == nil && generationReview == nil
    }

    func startCreation(idea: String = "") {
        guard canStartCreation, !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
        stopTimelinePlayback()
        errorMessage = nil
        creationSession = CreationSession(source: workspace, recipe: recipe, idea: idea)
    }

    private func setting(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    var effectiveStorytellerModel: String { setting(storytellerModel, fallback: storytellerPreset.defaultModel) }
    var effectiveStorytellerURL: String { setting(storytellerBaseURL, fallback: storytellerPreset.defaultBaseURL) }
    var effectiveImageModel: String { setting(imageModel, fallback: imagePreset.defaultModel) }
    var effectiveImageBaseURL: String { setting(imageBaseURL, fallback: imagePreset.defaultBaseURL) }

    var storytellerCredentialReady: Bool {
        !effectiveStorytellerURL.isEmpty && !effectiveStorytellerModel.isEmpty
            && credentialStatuses.contains { $0.account == .storyteller && $0.configured }
    }

    var imageCredentialReady: Bool {
        !effectiveImageBaseURL.isEmpty && !effectiveImageModel.isEmpty
            && credentialStatuses.contains { $0.account == imagePreset.credentialAccount && $0.configured }
    }

    func storytellerProvider() throws -> OpenAICompatibleStoryteller {
        guard storytellerCredentialReady else {
            throw ProviderError.invalidEndpoint(t("请先设置编剧模型与密钥。", "Set up the storyteller model and key first."))
        }
        let key = try CredentialResolver(store: keychainStore).resolve(for: .storyteller)
        return OpenAICompatibleStoryteller(apiKey: key, baseURL: effectiveStorytellerURL, model: effectiveStorytellerModel)
    }

    func presentQueuedReview() {
        guard let id = reviewAfterDismiss else { return }
        reviewAfterDismiss = nil
        generateFrames(targetFrameID: id)
    }

    func cancelGeneration() {
        generationTask?.cancel()
        finishGeneration()
        showToast(t("已停止绘制，已完成画面均已保留", "Generation stopped — completed frames kept"))
    }

    /// All drawing entry points stop here until the user reviews the exact scope.
    func generateFrames(targetFrameID: String? = nil) {
        guard let ws = workspace, let current = recipe, canStartCreation,
              !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
        stopTimelinePlayback()
        errorMessage = nil
        guard (try? ws.loadRecipe()) == current else {
            errorMessage = t("磁盘上的分镜已变化，请刷新后重试。", "Storyboard changed on disk. Reload and retry.")
            return
        }
        let report = RecipeValidator.validate(current, workspace: ws)
        if let issue = report.issues.first(where: {
            $0.severity == .error || ["MISSING_ANCHOR_REFERENCE", "MISSING_CHARACTER_SHEET"].contains($0.code)
        }) {
            errorMessage = issue.message
            return
        }
        let hasFrame = ws.resolveAnchorFrameID(for: current) != nil
        let single = targetFrameID ?? (hasFrame ? nil : selectedFrameID ?? current.keyframes.first?.id)
        let ids = current.keyframes.filter { frame in
            if let single { return frame.id == single }
            return ws.resolveFrameURL(for: frame.id) == nil
        }.map(\.id)
        guard !ids.isEmpty, hasFrame || single != nil else {
            showToast(t("无需补画，请检查项目中的画面。", "No missing frames. Check the project images."))
            return
        }
        if let frame = current.keyframes.first(where: { $0.id == single }) { selectFrame(frame) }
        generationReview = GenerationReview(
            workspace: ws, recipe: current, frameIDs: ids, isBatch: single == nil,
            anchorURL: ws.resolveAnchorImageURL(for: current), targetURL: single.flatMap { ws.resolveFrameURL(for: $0) }
        )
    }

    func confirmGeneration(_ review: GenerationReview, instruction: String = "") {
        guard generationReview?.id == review.id, imageCredentialReady, !isGeneratingFrames, !isBusy else { return }
        generationReview = nil
        let ws = review.workspace
        let current = review.recipe
        let targetFrameID = review.isBatch ? nil : review.frameIDs.first
        guard workspace == ws, recipe == current, (try? ws.loadRecipe()) == current,
              review.anchorURL == ws.resolveAnchorImageURL(for: current),
              review.targetURL == targetFrameID.flatMap({ ws.resolveFrameURL(for: $0) }),
              !review.isBatch || ws.resolveAnchorFrameID(for: current) != nil else {
            errorMessage = t("项目已变化，请刷新后重新确认。", "The project changed. Reload and review again.")
            return
        }

        lastPackResult = nil
        qaReport = nil
        isGeneratingFrames = true
        generationID = review.id
        generationCompletedCount = 0
        generationTotalCount = review.frameIDs.count
        activeGenerationFrameID = review.frameIDs.first
        queuedGenerationFrameIDs = Set(review.frameIDs)

        let selectedPreset = imagePreset
        let chosenModel = effectiveImageModel
        let chosenBaseURL = effectiveImageBaseURL
        let chosenGeminiStyle = imageGeminiAPIStyle

        generationTask = Task {
            do {
                let resolver = CredentialResolver(store: keychainStore)
                let provider: any ImageEditProvider
                switch selectedPreset {
                case .gemini:
                    let apiKey = try resolver.resolve(for: .gemini)
                    provider = GeminiImageProvider(
                        apiKey: apiKey,
                        model: chosenModel,
                        apiStyle: chosenGeminiStyle,
                        baseURL: chosenBaseURL.isEmpty ? GeminiImageProvider.defaultBaseURL : chosenBaseURL
                    )
                case .openai:
                    let apiKey = try resolver.resolve(for: .openai)
                    provider = OpenAIImageProvider(
                        identifier: "openai",
                        apiKey: apiKey,
                        model: chosenModel.isEmpty ? OpenAIImageProvider.defaultModel : chosenModel,
                        baseURL: chosenBaseURL.isEmpty ? OpenAIImageProvider.defaultBaseURL : chosenBaseURL
                    )
                case .other:
                    let apiKey = try resolver.resolve(for: .customImage)
                    guard !chosenBaseURL.isEmpty else {
                        throw ProviderError.invalidEndpoint("请在「设置 → 生图模型」中填写自定义 API 地址")
                    }
                    provider = OpenAIImageProvider(
                        identifier: "custom",
                        apiKey: apiKey,
                        model: chosenModel,
                        baseURL: chosenBaseURL
                    )
                }

                let records = try await GenerationOrchestrator.generate(
                    workspace: ws,
                    provider: provider,
                    targetFrameID: targetFrameID,
                    approvedFrameIDs: review.frameIDs,
                    approvedRecipe: current,
                    redrawInstruction: review.targetURL == nil ? nil : instruction,
                    onProgress: { _, _, frameID in
                        Task { @MainActor in
                            guard self.generationID == review.id, self.workspace == ws else { return }
                            self.activeGenerationFrameID = frameID
                        }
                    },
                    onFrameCompleted: { record in
                        Task { @MainActor in
                            guard self.generationID == review.id, self.workspace == ws else { return }
                            self.generationCompletedCount += 1
                            self.queuedGenerationFrameIDs.remove(record.frameID)
                            self.refreshSingleFrameAsset(frameID: record.frameID, workspace: ws)
                        }
                    }
                )
                guard !Task.isCancelled, generationID == review.id else { return }
                finishGeneration()
                guard workspace == ws else { return }
                reloadFromDisk()
                if !records.isEmpty, missingFrameCount == 0 {
                    runQA(autoAlign: false, reviewWhenDone: review.isBatch)
                } else if !records.isEmpty {
                    showToast(t("请检查画面，满意后可补齐剩余 \(missingFrameCount) 张。",
                                "Review the image before drawing the remaining \(missingFrameCount)."))
                }
            } catch {
                guard !Task.isCancelled, generationID == review.id else { return }
                finishGeneration()
                guard workspace == ws else { return }
                reloadFromDisk()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func finishGeneration() {
        generationID = nil
        isGeneratingFrames = false
        activeGenerationFrameID = nil
        queuedGenerationFrameIDs.removeAll()
        generationTask = nil
    }

    private func refreshSingleFrameAsset(frameID: String, workspace ws: ProjectWorkspace) {
        if let url = ws.resolveFrameURL(for: frameID) {
            if let stageImg = Self.makeFastThumbnail(at: url, maxPixelSize: 2560) ?? NSImage(contentsOf: url) {
                frameImages[frameID] = stageImg
            }
            if let thumb = Self.makeFastThumbnail(at: url, maxPixelSize: 280) {
                frameThumbnails[frameID] = thumb
            }
            if let dims = Self.readPixelDimensions(at: url) {
                frameDimensions[frameID] = dims
            }
        }
        if let versions = try? ws.listHistory(for: frameID) {
            historyByFrame[frameID] = versions
            for v in versions where historyThumbnails[v.url] == nil {
                if let thumb = Self.makeFastThumbnail(at: v.url, maxPixelSize: 160) {
                    historyThumbnails[v.url] = thumb
                }
            }
        }
        if let recipe {
            validationReport = RecipeValidator.validate(recipe, workspace: ws)
        }
    }

    func runQA(autoAlign: Bool, reviewWhenDone: Bool = false) {
        guard let ws = workspace, !isGeneratingFrames, !isBusy else { return }
        lastPackResult = nil
        guard !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
        isBusy = true
        busyMessage = recipe?.mode == .comic
            ? t("正在检查画面尺寸…", "Checking image dimensions…")
            : autoAlign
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
                    self.isBusy = false
                    self.busyMessage = ""
                    guard self.workspace == ws else { return }
                    self.reloadFromDisk()
                    self.qaReport = report
                    if report.passed {
                        self.showToast(self.recipe?.mode == .comic
                            ? self.t("画面尺寸一致，请审片确认角色与场景。", "Sizes match. Review character and scene continuity.")
                            : self.t("画面对齐检查通过。", "Alignment check passed."))
                    } else {
                        self.showToast(self.t(
                            "检查发现：\(report.needsAutoAlignCount) 张可自动对齐，\(report.rejectedCount) 张建议重画，\(report.missingCount) 张未生成",
                            "Found: \(report.needsAutoAlignCount) auto-alignable, \(report.rejectedCount) need redraw, \(report.missingCount) missing"
                        ))
                    }
                    if reviewWhenDone && !self.showExportSheet {
                        self.showContinuityReview = true
                    }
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
        guard let ws = workspace, !isGeneratingFrames, !isBusy else { return }
        lastPackResult = nil
        guard saveCurrentRecipe(silent: true) else { return }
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
                    if autoAlign { self.reloadFromDisk() }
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

    func openSystemWallpaperSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Keychain Credentials

    func refreshCredentialStatuses() {
        credentialStatuses = CredentialResolver(store: keychainStore).allStatuses()
    }

    /// Reads the locally stored Keychain secret for the native Settings password field (never logged or written to disk).
    func loadKeychainSecretForSettings(for account: CredentialAccount) -> String {
        (try? keychainStore.getSecret(for: account)) ?? ""
    }

    func saveKeychainSecret(_ secret: String, for account: CredentialAccount) {
        do {
            try keychainStore.setSecret(secret, for: account)
            refreshCredentialStatuses()
            credentialVerifications.removeValue(forKey: account)
            showSettingsFeedback(t("已写入钥匙串，正在验证是否生效...", "Saved to Keychain, verifying..."), isError: false)
            verifyCredential(for: account, announceToast: true)
        } catch {
            errorMessage = error.localizedDescription
            showSettingsFeedback(error.localizedDescription, isError: true)
        }
    }

    func verifyCredential(for account: CredentialAccount, announceToast: Bool = false) {
        guard !verifyingAccounts.contains(account) else { return }
        let resolver = CredentialResolver(store: keychainStore)
        guard let secret = try? resolver.resolve(for: account) else {
            credentialVerifications[account] = CredentialVerificationResult(
                account: account,
                state: .unconfigured,
                message: t("未配置密钥", "No API key configured.")
            )
            return
        }

        let baseURLOverride: String?
        switch account {
        case .gemini:
            let custom = imagePreset == .gemini ? imageBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            baseURLOverride = custom.isEmpty ? recipe?.providers?.imageProvider.baseURL : custom
        case .storyteller:
            let custom = storytellerBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            baseURLOverride = custom.isEmpty ? recipe?.providers?.storyteller?.baseURL : custom
        case .openai:
            let custom = imagePreset == .openai ? imageBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            baseURLOverride = custom.isEmpty ? nil : custom
        case .customImage:
            let custom = imageBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            baseURLOverride = custom.isEmpty ? nil : custom
        }

        verifyingAccounts.insert(account)
        Task {
            let result = await CredentialValidator.verify(
                account: account,
                apiKey: secret,
                baseURLOverride: baseURLOverride
            )
            self.verifyingAccounts.remove(account)
            self.credentialVerifications[account] = result

            if result.state == .valid, !result.availableModels.isEmpty {
                self.availableModelsByAccount[account] = result.availableModels
                self.persistCachedAvailableModels()

                // Auto-select the top live model if the current field is blank or an unconfigured default
                if account == .storyteller,
                   self.storytellerModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let first = result.availableModels.first {
                    self.storytellerModel = first.id
                }
                if account == self.imagePreset.credentialAccount,
                   self.imageModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let first = result.availableModels.first {
                    self.imageModel = first.id
                }
            }

            if announceToast {
                switch result.state {
                case .valid:
                    let msText = result.latencyMs.map { " (\($0) ms)" } ?? ""
                    let count = result.availableModels.count
                    let msg: String
                    if count > 0 {
                        msg = self.t(
                            "密钥验证通过，已拉取 \(count) 个可用模型\(msText)",
                            "Key verified & loaded \(count) available model(s)\(msText)"
                        )
                    } else {
                        msg = self.t("密钥验证通过，已生效\(msText)", "API key verified and active\(msText)")
                    }
                    self.showToast(msg)
                    self.showSettingsFeedback(msg, isError: false)
                case .invalid:
                    let msg = self.t("密钥已保存但验证未通过，请检查是否复制完整", "Key saved, but authentication failed")
                    self.showSettingsFeedback(msg, isError: true)
                case .networkError:
                    let msg = self.t("密钥已保存，但网络连接失败（请检查网络或代理）", "Key saved, but network check failed")
                    self.showSettingsFeedback(msg, isError: true)
                case .unconfigured:
                    break
                }
            }
        }
    }

    func verifyConfiguredCredentialsIfNeeded() {
        refreshCredentialStatuses()
        for status in credentialStatuses where status.configured {
            if credentialVerifications[status.account] == nil && !verifyingAccounts.contains(status.account) {
                verifyCredential(for: status.account, announceToast: false)
            }
        }
    }

    func deleteKeychainSecret(for account: CredentialAccount) {
        do {
            try keychainStore.deleteSecret(for: account)
            credentialVerifications.removeValue(forKey: account)
            availableModelsByAccount.removeValue(forKey: account)
            persistCachedAvailableModels()
            verifyingAccounts.remove(account)
            refreshCredentialStatuses()
            let msg = t("已从本机钥匙串清除密钥", "Removed key from macOS Keychain")
            showToast(msg)
            showSettingsFeedback(msg, isError: false)
        } catch {
            errorMessage = error.localizedDescription
            showSettingsFeedback(error.localizedDescription, isError: true)
        }
    }

    private static let cachedModelsDefaultsKey = "dsw.cachedAvailableModels.v1"

    private func loadCachedAvailableModels() {
        guard let data = UserDefaults.standard.data(forKey: Self.cachedModelsDefaultsKey),
              let decoded = try? JSONDecoder().decode([String: [ProviderModelOption]].self, from: data) else {
            return
        }
        var mapped: [CredentialAccount: [ProviderModelOption]] = [:]
        for (raw, list) in decoded {
            if let acc = CredentialAccount(rawValue: raw) {
                mapped[acc] = list
            }
        }
        availableModelsByAccount = mapped
    }

    private func persistCachedAvailableModels() {
        var raw: [String: [ProviderModelOption]] = [:]
        for (acc, list) in availableModelsByAccount {
            raw[acc.rawValue] = list
        }
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: Self.cachedModelsDefaultsKey)
        }
    }

    private func showSettingsFeedback(_ message: String, isError: Bool) {
        settingsStatusMessage = message
        settingsStatusIsError = isError
        settingsBannerDismissTask?.cancel()
        settingsBannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.settingsStatusMessage = nil
        }
    }

    // MARK: - Fast ImageIO Thumbnail & Metadata Helpers

    private static func makeFastThumbnail(at url: URL, maxPixelSize: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private static func readPixelDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return (width, height)
    }
}
