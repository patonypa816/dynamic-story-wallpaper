import AppKit
import DynamicStoryCore
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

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
        didSet {
            Self.persistEndpoint(storytellerBaseURL, key: Self.storytellerBaseURLKey)
        }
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
        didSet {
            Self.persistEndpoint(imageBaseURL, key: Self.imageBaseURLKey)
        }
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
    var canvas: FrameCanvas?
    var validationReport: ValidationReport?
    var qaReport: QAReport?
    var lastPackResult: PackResult?
    var credentialStatuses: [CredentialStatus] = []
    var storedCredentialAccounts: Set<CredentialAccount> = []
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
    private var verificationIDs: [CredentialAccount: UUID] = [:]

    init() {
        loadRecentProjects()
        // Retire the official endpoint's discontinued default. Leave private gateways untouched.
        if imagePreset == .openai, effectiveImageBaseURL == OpenAIImageProvider.defaultBaseURL,
           imageModel == "gpt-image-1" { imageModel = OpenAIImageProvider.defaultModel }
        loadCachedAvailableModels()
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
        if let target = canvas?.size, let actual = canvas?.dimensions[qa.frameID], actual != target {
            return t("本幕为 \(actual)，请在「导出」中统一为 \(target)。", "This frame is \(actual). Use Export to fit it to \(target).")
        }
        if qa.status == .passed, recipe?.mode == .comic {
            return t("尺寸一致。请目视检查角色与场景衔接。", "Size matches. Check the characters and scene visually.")
        }
        if qa.frameID == qaReport?.anchorFrameID {
            return t("基准底图，其余画面会以它的构图为准保持对齐。", "Reference anchor frame for keeping the scene aligned.")
        }
        switch qa.status {
        case .passed:
            return t(
                String(format: "对齐检查通过，边缘相似度 %.1f%%。请预览过渡效果。", qa.edgeSimilarity * 100),
                String(format: "Alignment passed at %.1f%% edge similarity. Preview the transition.", qa.edgeSimilarity * 100)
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
            return t(
                String(format: "偏移 %.1f px，边缘相似度 %.1f%%。请对照母图检查结构和光影，替换或重画这一幕。", qa.offsetMagnitude, qa.edgeSimilarity * 100),
                String(format: "Shift %.1f px, edge similarity %.1f%%. Check structure and light against the anchor, then replace or redraw this frame.", qa.offsetMagnitude, qa.edgeSimilarity * 100)
            )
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
        guard preset != storytellerPreset else { return }
        storytellerPreset = preset
        storytellerBaseURL = preset.defaultBaseURL
        storytellerModel = preset.defaultModel
        endpointChanged(.storyteller)
    }

    func applyImagePreset(_ preset: ImageProviderPreset) {
        guard preset != imagePreset else { return }
        imagePreset = preset
        imageBaseURL = preset.defaultBaseURL
        imageModel = preset.defaultModel
        endpointChanged(preset.credentialAccount)
    }

    /// Returns available Storyteller models (live-fetched from the API when verified, or curated fallback presets).
    func storytellerModelChoices() -> (models: [ProviderModelOption], isLive: Bool) {
        if let live = availableModelsByAccount[.storyteller], !live.isEmpty {
            return (live, true)
        }
        // If Storyteller uses Gemini and user hasn't added a separate storyteller key, reuse Gemini's live chat models.
        if effectiveStorytellerURL == StorytellerPreset.gemini.defaultBaseURL,
           effectiveImageBaseURL == GeminiImageProvider.defaultBaseURL,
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
        guard workspace != nil, !isBusy else { return }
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
            guard !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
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
        canvas = nil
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
        guard canStartCreation, !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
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
        guard canStartCreation, !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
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
        guard canStartCreation, !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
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
        stopTimelinePlayback()
        autoSaveTask?.cancel()
        self.workspace = ws
        self.errorMessage = nil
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
                // Bound the stage preview cache, keeping full-size images on disk.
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

        canvas = FrameCanvas(workspace: ws, recipe: recipe)
        qaReport = ws.recentQAReport(for: recipe)
    }

    /// Recheck disk files even when the project was last opened before an external edit.
    func presentExport() {
        guard canStartCreation, let ws = workspace, let recipe,
              !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
        stopTimelinePlayback()
        guard (try? ws.loadRecipe()) == recipe else {
            errorMessage = t("磁盘上的分镜已变化，请重新载入项目。", "The storyboard changed on disk. Reload the project.")
            return
        }
        errorMessage = nil
        validationReport = RecipeValidator.validate(recipe, workspace: ws)
        canvas = FrameCanvas(workspace: ws, recipe: recipe)
        qaReport = ws.recentQAReport(for: recipe)
        showExportSheet = true
    }

    func fitCanvas(_ reviewed: FrameCanvas) {
        guard !isBusy, !isGeneratingFrames, let ws = workspace, let recipe,
              (try? ws.loadRecipe()) == recipe, reviewed == canvas else {
            errorMessage = t("项目已变化，请重新检查画布。", "The project changed. Check the canvas again.")
            return
        }
        isBusy = true
        errorMessage = nil
        busyMessage = t("正在保存原图并统一尺寸…", "Archiving originals and fitting images…")
        Task {
            defer { isBusy = false; busyMessage = "" }
            do {
                try await Task.detached { try reviewed.fitConflicts(in: ws) }.value
                guard workspace == ws else { return }
                reloadFromDisk()
                showToast(t("已统一尺寸，原图保存在历史记录。", "Images fitted. Originals are in History."))
            } catch {
                if workspace == ws { reloadFromDisk() }
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Marks the in-memory recipe as modified and schedules a quiet debounced auto-save
    /// so user edits persist smoothly and stay synced with `dsw` CLI.
    func markRecipeDirty() {
        lastPackResult = nil
        hasUnsavedChanges = true
        qaReport = nil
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
            canvas = FrameCanvas(workspace: ws, recipe: recipe)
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

    /// Scrubbing updates the preview and active sidebar frame on each drag.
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
        guard let ws = workspace, var current = recipe, canStartCreation else { return }
        var nextNum = current.keyframes.count + 1
        var candidateID = String(format: "k%02d", nextNum)
        let existingIDs = Set(current.keyframes.map(\.id))
        while existingIDs.contains(candidateID) || ws.resolveFrameURL(for: candidateID) != nil
                || FileManager.default.fileExists(atPath: ws.historyDirectory.appendingPathComponent(candidateID).path) {
            nextNum += 1
            candidateID = String(format: "k%02d", nextNum)
        }
        let lastMinutes = current.keyframes.map(\.time.minutesSinceMidnight).max() ?? 480
        let preferred = (lastMinutes + 60) % 1440
        let existingMinutes = Set(current.keyframes.map(\.time.minutesSinceMidnight))
        let offsets = stride(from: 0, to: 1440, by: 30).map { $0 } + Array(1..<1440)
        guard let newMinutes = offsets.lazy.map({ (preferred + $0) % 1440 }).first(where: { !existingMinutes.contains($0) }) else {
            errorMessage = t("一天内已没有空余分钟。", "All minutes are in use.")
            return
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
        if current.mode == .comic || current.schedule.targetFrameCount < current.keyframes.count {
            current.schedule.targetFrameCount = current.keyframes.count
        }
        recipe = current
        selectFrame(newFrame)
        inspectorTab = .frame
        saveCurrentRecipe()
    }

    func deleteKeyframe(id: String) {
        guard canStartCreation, var current = recipe, current.keyframes.count > 2,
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
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP, .tiff]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        importFrameImage(from: url, for: frameID)
    }

    func importFrameImage(from url: URL, for frameID: String) {
        guard canStartCreation, let ws = workspace, let recipe,
              recipe.keyframes.contains(where: { $0.id == frameID }),
              !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
        do {
            let original = try Data(contentsOf: url)
            guard let source = CGImageSourceCreateWithData(original as CFData, nil),
                  let identifier = CGImageSourceGetType(source) as String?,
                  let type = UTType(identifier),
                  [.png, .jpeg, .heic, .webP, .tiff].contains(type),
                  let loaded = try? ImageCodec.loadCGImage(at: url),
                  CGImageSourceGetStatus(source) == .statusComplete else {
                errorMessage = t("请选择可读取的 PNG、JPG、HEIC、TIFF 或 WebP 图片。", "Choose a readable PNG, JPG, HEIC, TIFF or WebP image.")
                return
            }
            let current = FrameCanvas(workspace: ws, recipe: recipe)
            let actual = FrameSize(width: loaded.width, height: loaded.height)
            let target = current.size ?? recipe.keyframes.compactMap { current.dimensions[$0.id] }.first
            var data = original
            var ext = type.preferredFilenameExtension ?? "png"
            if let target, target != actual, current.dimensions.keys.contains(where: { $0 != frameID }) {
                let alert = NSAlert()
                alert.messageText = t("将 \(actual) 放入 \(target) 画布？", "Fit \(actual) to the \(target) canvas?")
                alert.informativeText = t(
                    "将等比缩放并从中心裁切，边缘可能被裁去。只修改项目副本，已有画面会保留在历史记录中。",
                    "Scales proportionally and crops the edges around the center. The source is untouched and any previous frame is kept in History."
                )
                let fitted = try ImageCodec.centerCrop(loaded, to: target)
                let previewWidth = min(360.0, 210.0 * CGFloat(target.width) / CGFloat(target.height))
                let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: previewWidth,
                                                       height: previewWidth * CGFloat(target.height) / CGFloat(target.width)))
                preview.image = NSImage(cgImage: fitted, size: .zero)
                preview.imageScaling = .scaleProportionallyUpOrDown
                alert.accessoryView = preview
                alert.addButton(withTitle: t("按预览导入", "Import as Shown"))
                alert.addButton(withTitle: t("取消", "Cancel")).keyEquivalent = "\u{1b}"
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                data = try ImageCodec.encodePNG(fitted)
                ext = "png"
            } else if type == .tiff {
                data = try ImageCodec.encodePNG(loaded)
                ext = "png"
            }
            guard workspace == ws, self.recipe == recipe, try ws.loadRecipe() == recipe,
                  current == FrameCanvas(workspace: ws, recipe: recipe) else {
                errorMessage = t("项目已变化，请重新导入。", "The project changed. Import the image again.")
                return
            }
            try ws.saveFrameImage(data, for: frameID, fileExtension: ext)
            reloadFromDisk()
            showToast(t("已导入画面，源文件保留在原处。", "Image imported. Your source file is unchanged."))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restoreHistoryVersion(_ version: HistoryVersion, for frameID: String) {
        guard let ws = workspace, canStartCreation else { return }
        do {
            _ = try ws.restoreHistory(version, for: frameID)
            reloadFromDisk()
            showToast(t("已恢复到选中的历史版本", "Restored selected historical version"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteHistoryVersion(_ version: HistoryVersion, for frameID: String) {
        guard let ws = workspace, canStartCreation else { return }
        do {
            try ws.deleteHistory(version)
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
                // Advance by elapsed time so a busy main thread cannot slow the entire day.
                let clock = ContinuousClock()
                var previous = clock.now
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                    guard let self, self.isPlayingTimeline else { break }
                    let now = clock.now
                    let elapsed = previous.duration(to: now).components
                    previous = now
                    let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18
                    let delta = seconds * 1440.0 / max(2.0, self.playbackDurationSeconds)
                    self.currentMinute = (self.currentMinute + delta).truncatingRemainder(dividingBy: 1440.0)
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
        refreshCredentialStatuses()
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
        let credentials = try endpointCredentials(for: .storyteller)
        return try OpenAICompatibleStoryteller(apiKey: credentials.resolve(), baseURL: credentials.baseURL,
                                               model: effectiveStorytellerModel)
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
        let drawingCanvas = FrameCanvas(workspace: ws, recipe: current)
        guard drawingCanvas.canDraw else {
            presentExport()
            errorMessage = t("画布需要处理，尚未发送任何请求。", "Fix the canvas first. No requests were sent.")
            return
        }
        let hasFrame = drawingCanvas.anchorID != nil
        let single = targetFrameID ?? (hasFrame ? nil : selectedFrameID ?? current.keyframes.first?.id)
        refreshCredentialStatuses()
        isBusy = true
        busyMessage = t("正在核对绘制范围和图片…", "Checking the drawing plan and its images…")
        Task {
            defer { isBusy = false; busyMessage = "" }
            do {
                let (ids, inputs) = try await Task.detached {
                    let ids = try GenerationOrchestrator.plannedFrameIDs(workspace: ws, recipe: current, targetFrameID: single)
                    let inputs = try GenerationOrchestrator.reviewImageInputs(
                        workspace: ws, recipe: current, targetFrameID: single, frameIDs: ids
                    )
                    return (ids, inputs)
                }.value
                guard workspace == ws, recipe == current, (try? ws.loadRecipe()) == current else {
                    errorMessage = t("项目已变化，请刷新后重试。", "The project changed. Reload and retry.")
                    return
                }
                guard !ids.isEmpty, hasFrame || single != nil else {
                    showToast(t("没有需要补画的空白画面。", "There are no missing frames."))
                    return
                }
                if let frame = current.keyframes.first(where: { $0.id == single }) { selectFrame(frame) }
                generationReview = GenerationReview(
                    workspace: ws, recipe: current, frameIDs: ids, isBatch: single == nil,
                    anchorURL: ws.resolveAnchorImageURL(for: current), targetURL: single.flatMap { ws.resolveFrameURL(for: $0) },
                    inputs: inputs, canvas: drawingCanvas
                )
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func confirmGeneration(_ review: GenerationReview, instruction: String = "") {
        guard generationReview?.id == review.id, imageCredentialReady, !isGeneratingFrames, !isBusy else { return }
        generationReview = nil
        let ws = review.workspace
        let current = review.recipe
        let targetFrameID = review.isBatch ? nil : review.frameIDs.first
        guard workspace == ws, recipe == current, (try? ws.loadRecipe()) == current,
              review.canvas == FrameCanvas(workspace: ws, recipe: current),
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
                let credentials = try EndpointCredentials(account: selectedPreset.credentialAccount,
                                                          baseURL: chosenBaseURL, store: keychainStore)
                let apiKey = try credentials.resolve()
                let provider: any ImageEditProvider
                switch selectedPreset {
                case .gemini:
                    provider = GeminiImageProvider(
                        apiKey: apiKey,
                        model: chosenModel,
                        apiStyle: chosenGeminiStyle,
                        baseURL: chosenBaseURL.isEmpty ? GeminiImageProvider.defaultBaseURL : chosenBaseURL
                    )
                case .openai:
                    provider = OpenAIImageProvider(
                        identifier: "openai",
                        apiKey: apiKey,
                        model: chosenModel.isEmpty ? OpenAIImageProvider.defaultModel : chosenModel,
                        baseURL: chosenBaseURL.isEmpty ? OpenAIImageProvider.defaultBaseURL : chosenBaseURL
                    )
                case .other:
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
                    approvedImageInputs: review.inputs,
                    redrawInstruction: review.targetURL == nil ? nil : instruction,
                    canvasPolicy: .fit,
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
                try ws.saveQAReport(report)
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
        guard !hasUnsavedChanges || saveCurrentRecipe(silent: true) else { return }
        guard let recipe, (try? ws.loadRecipe()) == recipe else {
            errorMessage = t("磁盘上的分镜已变化，请重新载入项目。", "The storyboard changed on disk. Reload the project.")
            return
        }
        let latest = FrameCanvas(workspace: ws, recipe: recipe)
        canvas = latest
        guard latest.isComplete else {
            errorMessage = t("请先处理下方画布问题。", "Resolve the canvas issues below first.")
            return
        }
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
                        guard self.isBusy, self.workspace == ws else { return }
                        self.busyMessage = self.t(
                            "正在合成第 \(cur) / \(total) 帧...",
                            "Encoding frame \(cur) of \(total)..."
                        )
                    }
                }
                await MainActor.run {
                    guard self.workspace == ws else { self.isBusy = false; return }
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
                    if self.workspace == ws {
                        self.reloadFromDisk()
                        if case HEICError.qaFailed(let report) = error {
                            self.qaReport = report
                            self.errorMessage = self.t("画面检查未通过，请处理下方标出的画面。", "Review the frames flagged below before exporting.")
                        } else {
                            self.errorMessage = error.localizedDescription
                        }
                    }
                    self.isBusy = false
                    self.busyMessage = ""
                }
            }
        }
    }

    func exportCleanRecipe() {
        guard let workspace, let recipe else { return }
        let panel = NSSavePanel()
        panel.title = t("导出可分享的纯文字配方（不含图片和密钥）", "Export Shareable Recipe (No Images, No API Keys)")
        panel.nameFieldStringValue = "\(ProjectWorkspace.sanitizeFilename(recipe.title, fallback: "recipe")).json"
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try workspace.exportSharedRecipe(recipe, to: url)
            showToast(t("已导出分享配方：\(url.lastPathComponent)", "Exported shareable recipe: \(url.lastPathComponent)"))
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch is InvalidRecipeDestination {
            errorMessage = t("请另选一个 .json 文件。分享副本不能覆盖当前的 project.json 或它的链接。",
                             "Choose a separate .json file. The share copy cannot replace project.json or its links.")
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

    private static func persistEndpoint(_ value: String, key: String) {
        if value.isEmpty || (try? ServiceEndpoint.validated(value)) != nil {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func endpointCredentials(for account: CredentialAccount) throws -> EndpointCredentials {
        let address = account == .storyteller ? effectiveStorytellerURL : effectiveImageBaseURL
        return try EndpointCredentials(account: account, baseURL: address, store: keychainStore)
    }

    func endpointChanged(_ account: CredentialAccount) {
        // Discard in-flight results before changing UI state. No credential is sent just by switching.
        verificationIDs[account] = nil
        verifyingAccounts.remove(account)
        credentialVerifications[account] = nil
        availableModelsByAccount[account] = nil
        settingsStatusMessage = nil
        refreshCredentialStatuses()
    }

    func refreshCredentialStatuses() {
        let destinations = [CredentialAccount.storyteller, imagePreset.credentialAccount].compactMap {
            try? endpointCredentials(for: $0)
        }
        credentialStatuses = destinations.map { $0.status() }
        storedCredentialAccounts = Set(destinations.filter(\.hasStoredSecret).map(\.account))
    }

    /// Retrieve a stored password only on an explicit reveal. Never prefill a different endpoint.
    func loadKeychainSecretForSettings(for account: CredentialAccount) -> String {
        (try? endpointCredentials(for: account).getSecret()) ?? ""
    }

    @discardableResult
    func saveKeychainSecret(_ secret: String, for account: CredentialAccount) -> Bool {
        do {
            try endpointCredentials(for: account).setSecret(secret)
            refreshCredentialStatuses()
            credentialVerifications[account] = nil
            showSettingsFeedback(t("已写入钥匙串，正在验证…", "Saved to Keychain. Verifying…"), isError: false)
            verifyCredential(for: account, announceToast: true, storedOnly: true)
            return true
        } catch {
            showSettingsFeedback(error.localizedDescription, isError: true)
            return false
        }
    }

    func verifyCredential(for account: CredentialAccount, announceToast: Bool = false, storedOnly: Bool = false) {
        guard !verifyingAccounts.contains(account) else { return }
        guard let destination = try? endpointCredentials(for: account) else {
            credentialVerifications[account] = CredentialVerificationResult(
                account: account,
                state: .unconfigured,
                message: t("未配置密钥", "No API key configured.")
            )
            return
        }

        let checkingInactiveKey = storedOnly && destination.status().source == .environment
        let verificationID = UUID()
        verificationIDs[account] = verificationID
        verifyingAccounts.insert(account)
        Task {
            let result = await destination.verify(storedOnly: storedOnly)
            guard self.verificationIDs[account] == verificationID else { return }
            self.verificationIDs[account] = nil
            self.verifyingAccounts.remove(account)
            guard (try? self.endpointCredentials(for: account).baseURL) == destination.baseURL else { return }
            // A saved key under an environment override must not change the active models or badge.
            if !checkingInactiveKey { self.credentialVerifications[account] = result }

            if !checkingInactiveKey, result.state == .valid, !result.availableModels.isEmpty {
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
                let message: String
                switch result.state {
                case .valid:
                    let count = result.availableModels.count
                    message = count > 0
                        ? self.t("模型列表已返回，共 \(count) 个模型", "Received a list of \(count) models")
                        : self.t("模型列表已返回，未找到匹配的模型", "Model list received. No matching models.")
                case .rateLimited:
                    message = self.t("服务限流（HTTP 429），暂未验证。请稍后手动重试。", "Rate limited (HTTP 429). Unverified. Try again later.")
                case .unconfirmed:
                    message = self.t("未收到可识别的模型列表，暂未验证。", "Unverified. No recognizable model list.")
                case .invalid:
                    message = self.t("服务拒绝验证，请检查密钥和权限。", "Verification rejected. Check the key and permissions.")
                case .networkError:
                    message = self.t("网络连接失败，请检查网络或代理。", "Network check failed. Check your network or proxy.")
                case .unconfigured:
                    message = self.t("未能读取待验证的密钥。", "Could not read the key to verify.")
                }
                let feedback = checkingInactiveKey
                    ? self.t("钥匙串密钥 · \(message) 当前仍优先使用环境变量。", "Keychain key · \(message) Environment key remains active.")
                    : message
                if result.state == .valid { self.showToast(feedback) }
                self.showSettingsFeedback(feedback, isError: result.state != .valid)
            }
        }
    }

    func deleteKeychainSecret(for account: CredentialAccount) {
        do {
            let credentials = try endpointCredentials(for: account)
            guard credentials.status().reusedAccount == nil else { return }
            try credentials.deleteSecret()
            verificationIDs[account] = nil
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

    private func modelCacheKey(_ account: CredentialAccount) -> String? {
        guard let endpoint = try? endpointCredentials(for: account) else { return nil }
        return "dsw.models.v2.\(account.rawValue).\(endpoint.baseURL)"
    }

    private func loadCachedAvailableModels() {
        for account in [CredentialAccount.storyteller, imagePreset.credentialAccount] {
            guard let key = modelCacheKey(account),
                  let data = UserDefaults.standard.data(forKey: key) else { continue }
            availableModelsByAccount[account] = try? JSONDecoder().decode([ProviderModelOption].self, from: data)
        }
    }

    private func persistCachedAvailableModels() {
        for account in [CredentialAccount.storyteller, imagePreset.credentialAccount] {
            guard let key = modelCacheKey(account) else { continue }
            if let list = availableModelsByAccount[account], let data = try? JSONEncoder().encode(list) {
                UserDefaults.standard.set(data, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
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

    static func makeFastThumbnail(at url: URL, maxPixelSize: Int) -> NSImage? {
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
        guard let size = try? FrameSize.read(at: url) else { return nil }
        return (size.width, size.height)
    }
}
