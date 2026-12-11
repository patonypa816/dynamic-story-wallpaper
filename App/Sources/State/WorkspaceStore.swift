import AppKit
import DynamicStoryCore
import Foundation
import Observation

enum StudioSection: String, CaseIterable, Identifiable, Hashable {
    case setup = "Project & Setup"
    case storyboard = "Storyboard"
    case review = "Review Studio"
    case export = "Export & Share"

    var id: String { rawValue }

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

    private var playbackTask: Task<Void, Never>?
    private let keychainStore = KeychainCredentialStore()

    init() {
        refreshCredentialStatuses()
    }

    // MARK: - Workspace Lifecycle

    func promptCreateNewProject(mode: WallpaperMode) {
        let panel = NSOpenPanel()
        panel.title = "Choose or Create Folder for New \(mode.rawValue.capitalized) Project"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Initialize Here"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let title = url.lastPathComponent.isEmpty ? "Untitled Wallpaper" : url.lastPathComponent
            let ws = try ProjectWorkspace.initialize(at: url, title: title, mode: mode, overwrite: false)
            try loadWorkspace(ws)
            selectedSection = .setup
            statusBanner = "Initialized \(mode.rawValue) project at \(ws.rootURL.path)"
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func promptOpenProject() {
        let panel = NSOpenPanel()
        panel.title = "Open Project Folder (containing project.json)"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Project"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let ws = try ProjectWorkspace.open(at: url)
            try loadWorkspace(ws)
            selectedSection = .review
            statusBanner = "Opened project: \(ws.rootURL.lastPathComponent)"
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadWorkspace(_ ws: ProjectWorkspace) throws {
        let loaded = try ws.loadRecipe()
        self.workspace = ws
        self.recipe = loaded
        self.selectedFrameID = loaded.keyframes.first?.id
        self.currentMinute = Double(loaded.schedule.lightAppearanceFrame.minutesSinceMidnight)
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
            statusBanner = "Saved project.json"
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Reference & BYO Frame Import

    func importReference(role: ReferenceRole) {
        guard let ws = workspace, var current = recipe else { return }
        let panel = NSOpenPanel()
        panel.title = role == .anchor ? "Select Anchor Photo or Artwork" : "Select Character / Style Reference"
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
            statusBanner = "Imported reference -> \(rel)"
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importFrameImage(for frameID: String) {
        guard let ws = workspace else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Image for Frame \(frameID) (BYO-Images)"
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
            _ = try ws.saveFrameImage(data, for: frameID, fileExtension: ext)
            reloadFromDisk()
            statusBanner = "Imported image for '\(frameID)' (previous archived to history/)"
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
            statusBanner = "Restored \(version.filename) for '\(frameID)'"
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
                    // 24 hours in ~6 seconds -> 12 simulated minutes per 50ms tick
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
        busyMessage = "Generating storyboard with LLM..."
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
                self.statusBanner = "Generated \(draft.keyframes.count)-frame storyboard '\(draft.title)'."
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
        busyMessage = anchorOnly ? "Generating anchor frame..." : (targetFrameID.map { "Regenerating \($0)..." } ?? "Generating keyframes...")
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
                        self.busyMessage = "Generating [\(cur)/\(total)] \(id)..."
                    }
                }
                self.reloadFromDisk()
                self.statusBanner = "Generated \(records.count) frame(s) via \(imgCfg.model)."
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
        busyMessage = autoAlign ? "Running QA & auto-aligning..." : "Running alignment QA..."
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
                        ? "QA Passed (\(report.frames.count) frames verified)."
                        : "QA found issues: \(report.rejectedCount) rejected, \(report.missingCount) missing, \(report.needsAutoAlignCount) need auto-align."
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
        busyMessage = "Packing native apple_desktop:h24 HEIC..."
        errorMessage = nil

        Task.detached { [ws] in
            do {
                let result = try HEICPacker.pack(
                    workspace: ws,
                    autoAlign: autoAlign
                ) { cur, total, label in
                    Task { @MainActor in
                        self.busyMessage = "Encoding [\(cur)/\(total)] \(label)..."
                    }
                }
                await MainActor.run {
                    self.lastPackResult = result
                    let mb = Double(result.fileSizeBytes) / (1024.0 * 1024.0)
                    self.statusBanner = String(format: "Exported %d frames -> %@ (%.2f MB)", result.frameCount, URL(fileURLWithPath: result.outputPath).lastPathComponent, mb)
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
        panel.title = "Export Clean Shareable Recipe (Zero Images, Zero Keys)"
        panel.nameFieldStringValue = "\(ProjectWorkspace.sanitizeFilename(recipe.title, fallback: "recipe")).json"
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var data = try encoder.encode(recipe.exportSanitized())
            data.append(0x0A)
            try data.write(to: url, options: .atomic)
            statusBanner = "Exported shareable recipe -> \(url.lastPathComponent)"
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
            statusBanner = "Saved \(account.displayName) key to macOS Login Keychain."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteKeychainSecret(for account: CredentialAccount) {
        do {
            try keychainStore.deleteSecret(for: account)
            refreshCredentialStatuses()
            statusBanner = "Removed \(account.displayName) key from Keychain."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
