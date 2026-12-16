import AppKit
import DynamicStoryCore
import Observation

/// Holds the text-only work in progress. It never participates in WorkspaceStore's auto-save.
@MainActor @Observable
final class CreationSession: Identifiable {
    enum Step: Int { case idea, direction, storyboard }
    let id = UUID()
    let source: ProjectWorkspace?
    let original: Recipe?
    var step: Step = .idea
    var idea: String
    var mode: WallpaperMode
    var driver: ScheduleDriver
    var count: Int
    var directions: [CreativeDirection] = []
    var selection = 0
    private var previousBrief: StoryboardRequest?
    private var previousStoryboard: StoryboardRequest?
    var draft: Recipe
    var trialID = ""
    private(set) var canApplyInPlace: Bool
    var applyInPlace: Bool
    var error: String?
    private(set) var task: Task<Void, Never>?

    init(source: ProjectWorkspace?, recipe: Recipe?, idea: String) {
        self.source = source
        original = recipe
        self.idea = idea
        mode = recipe?.mode ?? .comic
        driver = recipe?.schedule.effectiveDriver ?? .time
        count = min(24, max(2, recipe?.keyframes.count ?? 8))
        draft = recipe ?? .defaultTemplate(title: "", mode: .comic)
        let emptyWorkspace = Self.canReplaceStoryboard(in: source)
        canApplyInPlace = emptyWorkspace
        applyInPlace = emptyWorkspace
    }

    private static func canReplaceStoryboard(in workspace: ProjectWorkspace?) -> Bool {
        guard let workspace else { return false }
        // Check the folders, including frames whose IDs no longer occur in project.json.
        for folder in [workspace.framesDirectory, workspace.historyDirectory] {
            if FileManager.default.fileExists(atPath: folder.path) {
                guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
                      files.allSatisfy({ $0 == ".DS_Store" }) else { return false }
            }
        }
        return true
    }

    private var brief: StoryboardRequest {
        let night = original?.schedule.nightRange
        return StoryboardRequest(
            idea: idea.trimmingCharacters(in: .whitespacesAndNewlines), mode: mode, frameCount: count,
            nightStart: night?.start ?? TimeOfDay(minutesSinceMidnight: 1200),
            nightEnd: night?.end ?? TimeOfDay(minutesSinceMidnight: 480),
            direction: step == .direction ? directions[selection] : nil
        )
    }

    var resumableStep: Step? {
        guard step != .storyboard else { return nil }
        if brief == previousStoryboard, draft.schedule.driver == driver { return .storyboard }
        if step == .idea, brief == previousBrief { return .direction }
        return nil
    }

    func request(_ next: Step, using store: WorkspaceStore) {
        let request = brief
        guard task == nil, !request.idea.isEmpty else { return }
        error = nil
        task = Task {
            defer { if !Task.isCancelled { task = nil } }
            do {
                try Task.checkCancellation()
                let provider = try store.storytellerProvider()
                if next == .direction {
                    let results = try await provider.generateDirections(request)
                    try Task.checkCancellation()
                    previousBrief = request
                    previousStoryboard = nil
                    directions = results
                    selection = 0
                } else {
                    var recipe = try await provider.generateRecipeDraft(request)
                    try Task.checkCancellation()
                    recipe.schedule.driver = driver
                    recipe.canvas.imageSize = original?.canvas.imageSize ?? .k2
                    previousStoryboard = request
                    draft = recipe
                    trialID = recipe.keyframes[0].id
                    if step == .idea {
                        previousBrief = nil
                        directions = []
                    }
                }
                step = next
            } catch ProviderError.invalidResponse {
                if !Task.isCancelled {
                    self.error = next == .direction
                        ? store.t("编剧没有返回三个完整且不同的方向。请调整创意或重新构思。",
                                  "The storyteller didn’t return three complete, distinct directions. Edit your idea or try again.")
                        : store.t("分镜格式、幕数或时间不符合要求。请检查创意和设定后再试。",
                                  "The storyboard format, scene count or times didn’t match. Check your brief and try again.")
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    var validationIssue: ValidationIssue? {
        RecipeValidator.validate(draft).issues.first {
            $0.severity == .error || ["EMPTY_ART_STYLE", "EMPTY_KEYFRAME_DESCRIPTION"].contains($0.code)
        }
    }

    func save(using store: WorkspaceStore, trial: Bool, destination: URL? = nil) {
        guard step == .storyboard, task == nil, store.creationSession === self,
              validationIssue == nil, draft.keyframes.contains(where: { $0.id == trialID }) else { return }
        var result = draft
        result.keyframes.sort { $0.time < $1.time }
        result.styleBible.lockedElements.removeAll { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !directions.isEmpty {
            // A time edit can change which scene has a predecessor.
            for index in result.keyframes.indices {
                result.keyframes[index].reference = result.mode == .comic && index > 0 ? .anchorAndPrevious : .anchor
            }
        }
        do {
            let target: ProjectWorkspace
            if applyInPlace, let source, let original {
                guard store.workspace == source, store.recipe == original, try source.loadRecipe() == original,
                      Self.canReplaceStoryboard(in: source) else {
                    self.error = store.t("项目已变化，请另存为新项目。", "The project changed. Save as a new project.")
                    canApplyInPlace = false
                    applyInPlace = false
                    return
                }
                result.providers = original.providers
                result.references = original.references
                target = source
            } else {
                guard let url = destination ?? chooseDestination(store) else { return }
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    error = store.t("请使用新的文件夹名称。", "Choose an unused folder name.")
                    return
                }
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                target = ProjectWorkspace(rootURL: url)
            }
            try target.saveRecipe(result)
            try store.loadWorkspace(target)
            if let frame = result.keyframes.first(where: { $0.id == trialID }) { store.selectFrame(frame) }
            store.inspectorTab = .frame
            store.reviewAfterDismiss = trial ? trialID : nil
            store.creationSession = nil
            if !trial { store.showToast(store.t("分镜已保存，可继续调整或试画。", "Storyboard saved. Edit or try a frame when ready.")) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func chooseDestination(_ store: WorkspaceStore) -> URL? {
        let panel = NSSavePanel()
        panel.title = store.t("保存为新壁纸项目", "Save as a New Wallpaper Project")
        panel.nameFieldStringValue = ProjectWorkspace.sanitizeFilename(draft.title, fallback: "Wallpaper")
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct GenerationReview: Identifiable {
    let id = UUID()
    let workspace: ProjectWorkspace
    let recipe: Recipe
    let frameIDs: [String]
    let isBatch: Bool
    let anchorURL: URL?
    let targetURL: URL?
    let inputs: GenerationInputReview
    let canvas: FrameCanvas
}
