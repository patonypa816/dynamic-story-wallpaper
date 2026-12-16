import AppKit
import DynamicStoryCore

enum ExampleProject: String, CaseIterable, Identifiable {
    case cat = "window-cat"
    case elements = "five-elements"

    var id: String { rawValue }

    private var directory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("templates/\(rawValue)", isDirectory: true)
    }

    @MainActor
    func preview(night: Bool = false) -> NSImage? {
        let name = self == .cat ? "k01" : (night ? "k04_night" : "k02_day")
        guard let url = directory?.appendingPathComponent("frames/\(name).jpg") else { return nil }
        return WorkspaceStore.makeFastThumbnail(at: url, maxPixelSize: 1120)
    }

    /// Only the selected recipe and its images enter the editable copy. Never open a bundled project for writing.
    func makeCopy(language: AppLanguage) throws -> ProjectWorkspace {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        let source = directory.appendingPathComponent(language.isChinese ? "project.json" : "project.en.json")
        let recipe = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: source))
        let fm = FileManager.default
        let examples = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Dynamic Story Wallpaper/Examples", isDirectory: true)
        try fm.createDirectory(at: examples, withIntermediateDirectories: true)
        let name = ProjectWorkspace.sanitizeFilename(recipe.title, fallback: rawValue)
        var destination = examples.appendingPathComponent(name, isDirectory: true)
        var number = 1
        while fm.fileExists(atPath: destination.path) {
            number += 1
            destination = examples.appendingPathComponent("\(name) \(number)", isDirectory: true)
        }
        let staging = examples.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let project = ProjectWorkspace(rootURL: staging)
        try fm.copyItem(at: directory.appendingPathComponent("frames", isDirectory: true), to: project.framesDirectory)
        try project.saveRecipe(recipe)
        guard FrameCanvas(workspace: project, recipe: recipe).isComplete else { throw CocoaError(.fileReadCorruptFile) }
        try fm.moveItem(at: staging, to: destination)
        return ProjectWorkspace(rootURL: destination)
    }
}

extension WorkspaceStore {
    func openExample(_ example: ExampleProject) {
        guard canStartCreation, workspace == nil else { return }
        do {
            let copy = try example.makeCopy(language: appLanguage)
            try loadWorkspace(copy)
            if let first = sortedKeyframes.first { selectFrame(first) }
            inspectorTab = .frame
            showToast(t("已创建可编辑副本。按 ⌥⌘P 播放全天变化，⇧⌘R 在访达中查看。",
                        "Editable copy created. Press ⌥⌘P to play the day or ⇧⌘R to show the folder."))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
