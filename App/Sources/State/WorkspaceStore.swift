import AppKit
import DynamicStoryCore
import Foundation
import Observation

enum StudioSection: String, CaseIterable, Identifiable, Hashable {
    case setup
    case storyboard
    case review
    case export

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .setup: return lang.t("项目与配置", "Project & Setup")
        case .storyboard: return lang.t("分镜表", "Storyboard")
        case .review: return lang.t("审片工作台", "Review Studio")
        case .export: return lang.t("导出与分享", "Export & Share")
        }
    }

    var systemImage: String {
        switch self {
        case .setup: return "slider.horizontal.3"
        case .storyboard: return "list.bullet.rectangle.portrait"
        case .review: return "film"
        case .export: return "square.and.arrow.up"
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
    var selectedSection: StudioSection = .review
    var selectedFrameID: String?

    // Preview & 24-hour scrubber state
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
    var showSettingsSheet: Bool = false
    var showInspector: Bool = true

    private var playbackTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private let keychainStore = KeychainCredentialStore()

    init() {
        refreshCredentialStatuses()
        autoOpenCommandLineProjectIfProvided()
    }

    func showToast(_ message: String) {
        statusBanner = message
        errorMessage = nil
        bannerDismissTask?.cancel()
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.0))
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
                selectedSection = .review
            }
        }
        if let idx = args.firstIndex(of: "--section"), idx + 1 < args.count {
            if let sec = StudioSection(rawValue: args[idx + 1]) {
                selectedSection = sec
            }
        }
    }

    func t(_ zh: String, _ en: String) -> String {
        appLanguage.t(zh, en)
    }

    func modeLabel(_ mode: WallpaperMode) -> String {
        switch mode {
        case .lighting: return t("光影线", "Lighting")
        case .comic: return t("漫画线", "Comic")
        }
    }

    func qaStatusLabel(_ status: QAStatus) -> String {
        switch status {
        case .passed: return t("通过", "Passed")
        case .autoAligned: return t("已自动对齐", "Auto-Aligned")
        case .needsAutoAlign: return t("待微调对齐", "Needs Auto-Align")
        case .rejected: return t("偏移拦截", "Rejected")
        case .missing: return t("缺失帧", "Missing")
        }
    }

    func credentialDisplayName(_ account: CredentialAccount) -> String {
        switch account {
        case .gemini: return t("Gemini 生图 / 编辑 API", "Gemini Image API")
        case .storyteller: return t("编剧大模型（OpenAI 兼容）", "Storyteller LLM (OpenAI-Compatible)")
        case .openai: return t("OpenAI 图像 API（预留）", "OpenAI Images API (Optional)")
        }
    }

    // MARK: - Workspace Lifecycle

    func promptCreateNewProject(mode: WallpaperMode) {
        let panel = NSOpenPanel()
        panel.title = t(
            "选择或新建文件夹以初始化「\(modeLabel(mode))」项目",
            "Choose or Create Folder for New \(mode.rawValue.capitalized) Project"
        )
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = t("在此初始化", "Initialize Here")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let fallback = t("未命名动态壁纸", "Untitled Wallpaper")
            let title = url.lastPathComponent.isEmpty ? fallback : url.lastPathComponent
            let ws = try ProjectWorkspace.initialize(at: url, title: title, mode: mode, overwrite: false)
            try loadWorkspace(ws)
            selectedSection = .setup
            statusBanner = t(
                "已初始化\(modeLabel(mode))项目：\(ws.rootURL.path)",
                "Initialized \(mode.rawValue) project at \(ws.rootURL.path)"
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func promptOpenProject() {
        let panel = NSOpenPanel()
        panel.title = t(
            "打开项目文件夹（包含 project.json）",
            "Open Project Folder (containing project.json)"
        )
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = t("打开项目", "Open Project")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let ws = try ProjectWorkspace.open(at: url)
            try loadWorkspace(ws)
            selectedSection = .review
            statusBanner = t(
                "已打开项目：\(ws.rootURL.lastPathComponent)",
                "Opened project: \(ws.rootURL.lastPathComponent)"
            )
            errorMessage = nil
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
            statusBanner = t("已保存 project.json", "Saved project.json")
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Reference & BYO Frame Import

    func importReference(role: ReferenceRole) {
        guard let ws = workspace, var current = recipe else { return }
        let panel = NSOpenPanel()
        panel.title = role == .anchor
            ? t("选择自有母图（照片或画作）", "Select Anchor Photo or Artwork")
            : t("选择角色或风格参考图", "Select Character / Style Reference")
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
            statusBanner = t("已导入参考图 -> \(rel)", "Imported reference -> \(rel)")
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importFrameImage(for frameID: String) {
        guard let ws = workspace else { return }
        let panel = NSOpenPanel()
        panel.title = t("为帧 \(frameID) 导入本地图片（BYO-Images）", "Import Image for Frame \(frameID) (BYO-Images)")
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
            _ = try ws.saveFrameImage(data, for: frameID, fileExtension: ext)
            reloadFromDisk()
            statusBanner = t(
                "已为「\(frameID)」导入图片（旧版已自动归档至 history/）",
                "Imported image for '\(frameID)' (previous archived to history/)"
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restoreHistoryVersion(_ version: HistoryVersion, for frameID: String) {
        guard let ws = workspace else { return }
        do {
            _ = try ws.restoreHistory(version, for: frameID)
            reloadFromDisk()
            statusBanner = t(
                "已将「\(frameID)」回退到历史版本 \(version.filename)",
                "Restored \(version.filename) for '\(frameID)'"
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Timeline Playback

    var activeKeyframeAtCurrentTime: KeyframeSpec? {
        guard let recipe, !recipe.keyframes.isEmpty else { return nil }
        let sorted = recipe.keyframes.sorted { $0.time < $1.time }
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
        busyMessage = t("正在调用编剧大模型生成分镜表...", "Generating storyboard with LLM...")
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
                draft.providers = current.providers
                draft.references = current.references
                try ws.saveRecipe(draft)
                self.recipe = draft
                self.selectedFrameID = draft.keyframes.first?.id
                self.reloadFromDisk()
                self.statusBanner = self.t(
                    "已生成 \(draft.keyframes.count) 帧分镜表「\(draft.title)」",
                    "Generated \(draft.keyframes.count)-frame storyboard '\(draft.title)'."
                )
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
            ? t("正在试拍首张母图（Anchor）...", "Generating anchor frame...")
            : (targetFrameID.map { t("正在单帧重绘 \($0)...", "Regenerating \($0)...") } ?? t("正在批量生成关键帧...", "Generating keyframes..."))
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
                ) { cur, total, id in
                    Task { @MainActor in
                        self.busyMessage = self.t(
                            "正在生成 [\(cur)/\(total)] \(id)...",
                            "Generating [\(cur)/\(total)] \(id)..."
                        )
                    }
                }
                self.reloadFromDisk()
                self.statusBanner = self.t(
                    "已通过 \(imgCfg.model) 生成 \(records.count) 张画面。",
                    "Generated \(records.count) frame(s) via \(imgCfg.model)."
                )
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
            ? t("正在执行对齐质检并自动微调...", "Running QA & auto-aligning...")
            : t("正在执行边缘梯度对齐质检...", "Running alignment QA...")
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
                    self.statusBanner = report.passed
                        ? self.t("质检通过（已校验 \(report.frames.count) 帧）。", "QA Passed (\(report.frames.count) frames verified).")
                        : self.t(
                            "质检发现问题：\(report.rejectedCount) 帧拦截，\(report.missingCount) 帧缺失，\(report.needsAutoAlignCount) 帧待自动微调。",
                            "QA found issues: \(report.rejectedCount) rejected, \(report.missingCount) missing, \(report.needsAutoAlignCount) need auto-align."
                        )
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
        busyMessage = t("正在封装原生 apple_desktop:h24 HEIC...", "Packing native apple_desktop:h24 HEIC...")
        errorMessage = nil

        Task.detached { [ws] in
            do {
                let result = try HEICPacker.pack(
                    workspace: ws,
                    autoAlign: autoAlign
                ) { cur, total, label in
                    Task { @MainActor in
                        self.busyMessage = self.t(
                            "正在编码 [\(cur)/\(total)] \(label)...",
                            "Encoding [\(cur)/\(total)] \(label)..."
                        )
                    }
                }
                await MainActor.run {
                    self.lastPackResult = result
                    let mb = Double(result.fileSizeBytes) / (1024.0 * 1024.0)
                    let filename = URL(fileURLWithPath: result.outputPath).lastPathComponent
                    self.statusBanner = self.t(
                        String(format: "已导出 %d 帧动态壁纸 -> %@（%.2f MB）", result.frameCount, filename, mb),
                        String(format: "Exported %d frames -> %@ (%.2f MB)", result.frameCount, filename, mb)
                    )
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
        panel.title = t("导出纯净社区配方（零图片、零密钥）", "Export Clean Shareable Recipe (Zero Images, Zero Keys)")
        panel.nameFieldStringValue = "\(ProjectWorkspace.sanitizeFilename(recipe.title, fallback: "recipe")).json"
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var data = try encoder.encode(recipe.exportSanitized())
            data.append(0x0A)
            try data.write(to: url, options: .atomic)
            statusBanner = t("已导出纯净配方 -> \(url.lastPathComponent)", "Exported shareable recipe -> \(url.lastPathComponent)")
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
            statusBanner = t(
                "已将「\(credentialDisplayName(account))」密钥安全写入 macOS 钥匙串。",
                "Saved \(credentialDisplayName(account)) key to macOS Login Keychain."
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteKeychainSecret(for account: CredentialAccount) {
        do {
            try keychainStore.deleteSecret(for: account)
            refreshCredentialStatuses()
            statusBanner = t(
                "已从钥匙串清除「\(credentialDisplayName(account))」密钥。",
                "Removed \(credentialDisplayName(account)) key from Keychain."
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
