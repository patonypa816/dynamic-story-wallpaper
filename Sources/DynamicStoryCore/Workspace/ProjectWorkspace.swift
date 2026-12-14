import Foundation

public enum ReferenceRole: String, Sendable, Hashable, Codable {
    case anchor
    case characterSheet
}

public struct HistoryVersion: Sendable, Hashable, Codable, Identifiable {
    public var id: String { filename }
    public let frameID: String
    public let filename: String
    public let url: URL
    public let createdAt: Date

    public init(frameID: String, filename: String, url: URL, createdAt: Date) {
        self.frameID = frameID
        self.filename = filename
        self.url = url
        self.createdAt = createdAt
    }
}

public struct FrameSaveResult: Sendable, Hashable, Codable {
    public let frameID: String
    public let frameURL: URL
    public let archivedPreviousURL: URL?

    public init(frameID: String, frameURL: URL, archivedPreviousURL: URL?) {
        self.frameID = frameID
        self.frameURL = frameURL
        self.archivedPreviousURL = archivedPreviousURL
    }
}

public enum WorkspaceError: Error, LocalizedError, Sendable {
    case recipeAlreadyExists(URL)
    case recipeNotFound(URL)
    case frameNotFound(String)
    case invalidFrameID(String)
    case sourceFileNotFound(URL)
    case pathEscapesWorkspace(String)

    public var errorDescription: String? {
        switch self {
        case .recipeAlreadyExists(let url):
            return "A project already exists at \(url.path)."
        case .recipeNotFound(let url):
            return "Could not find project.json at \(url.path)."
        case .frameNotFound(let id):
            return "Frame image for '\(id)' was not found in frames/."
        case .invalidFrameID(let id):
            return "Invalid frame identifier '\(id)'."
        case .sourceFileNotFound(let url):
            return "Source file not found at \(url.path)."
        case .pathEscapesWorkspace(let path):
            return "Relative path '\(path)' escapes the project workspace."
        }
    }
}

/// Transparent folder workspace shared by `dsw` CLI, external AI agents, and the SwiftUI app.
public struct ProjectWorkspace: Sendable, Hashable {
    public static let supportedImageExtensions = ["png", "jpg", "jpeg", "webp", "heic"]

    public let rootURL: URL

    public var recipeURL: URL { rootURL.appendingPathComponent("project.json") }
    public var referencesDirectory: URL { rootURL.appendingPathComponent("references", isDirectory: true) }
    public var framesDirectory: URL { rootURL.appendingPathComponent("frames", isDirectory: true) }
    public var historyDirectory: URL { rootURL.appendingPathComponent("history", isDirectory: true) }
    public var previewsDirectory: URL { rootURL.appendingPathComponent("previews", isDirectory: true) }
    public var outputDirectory: URL { rootURL.appendingPathComponent("output", isDirectory: true) }

    private var anchorFrameSelectionURL: URL { referencesDirectory.appendingPathComponent("anchor-frame.txt") }

    public init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
    }

    /// Opens a workspace given either the project directory or a direct path to `project.json`.
    public static func open(at url: URL) throws -> ProjectWorkspace {
        let standardized = url.standardizedFileURL
        let root: URL
        if standardized.lastPathComponent == "project.json" {
            root = standardized.deletingLastPathComponent()
        } else {
            root = standardized
        }
        let workspace = ProjectWorkspace(rootURL: root)
        guard FileManager.default.fileExists(atPath: workspace.recipeURL.path) else {
            throw WorkspaceError.recipeNotFound(workspace.recipeURL)
        }
        return workspace
    }

    /// Creates the standard transparent directory layout and writes a starter `project.json`.
    public static func initialize(
        at directory: URL,
        title: String,
        mode: WallpaperMode,
        overwrite: Bool = false
    ) throws -> ProjectWorkspace {
        let workspace = ProjectWorkspace(rootURL: directory)
        if !overwrite && FileManager.default.fileExists(atPath: workspace.recipeURL.path) {
            throw WorkspaceError.recipeAlreadyExists(workspace.recipeURL)
        }
        try workspace.ensureDirectoriesExist()
        let recipe = Recipe.defaultTemplate(title: title, mode: mode)
        try workspace.saveRecipe(recipe)
        return workspace
    }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        for dir in [rootURL, referencesDirectory, framesDirectory, historyDirectory, previewsDirectory, outputDirectory] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public func loadRecipe() throws -> Recipe {
        guard FileManager.default.fileExists(atPath: recipeURL.path) else {
            throw WorkspaceError.recipeNotFound(recipeURL)
        }
        let data = try Data(contentsOf: recipeURL)
        let decoder = JSONDecoder()
        return try decoder.decode(Recipe.self, from: data)
    }

    public func saveRecipe(_ recipe: Recipe) throws {
        try ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(recipe)
        data.append(0x0A) // trailing newline for clean Git diffs
        try data.write(to: recipeURL, options: .atomic)
    }

    public func resolveRelativePath(_ relativePath: String) -> URL {
        rootURL.appendingPathComponent(relativePath).standardizedFileURL
    }

    /// Resolves `frames/<frameID>.<ext>` across supported image extensions (BYO-Images friendly).
    public func resolveFrameURL(for frameID: String) -> URL? {
        guard (try? validateSafeID(frameID)) != nil else { return nil }
        let fm = FileManager.default
        for ext in Self.supportedImageExtensions {
            let candidate = framesDirectory.appendingPathComponent("\(frameID).\(ext)")
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// Saves a new image for `frameID`. If an image already exists, archives it atomically to `history/<frameID>/` first.
    @discardableResult
    public func saveFrameImage(
        _ data: Data,
        for frameID: String,
        fileExtension: String = "png"
    ) throws -> FrameSaveResult {
        try validateSafeID(frameID)
        try ensureDirectoriesExist()

        let ext = fileExtension.lowercased()
        if Self.supportedImageExtensions.contains(ext) {
            try rememberAnchorWhenSaving(frameID: frameID)
        }

        let fm = FileManager.default
        var archivedURL: URL?

        if let existingURL = resolveFrameURL(for: frameID) {
            archivedURL = try archiveExistingFrame(at: existingURL, frameID: frameID)
            if existingURL.pathExtension.lowercased() != ext {
                try? fm.removeItem(at: existingURL)
            }
        }

        let targetURL = framesDirectory.appendingPathComponent("\(frameID).\(ext)")
        try data.write(to: targetURL, options: .atomic)
        return FrameSaveResult(frameID: frameID, frameURL: targetURL, archivedPreviousURL: archivedURL)
    }

    public func listHistory(for frameID: String) throws -> [HistoryVersion] {
        try validateSafeID(frameID)
        let dir = historyDirectory.appendingPathComponent(frameID, isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else {
            return []
        }
        let urls = try fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        let versions: [HistoryVersion] = urls.compactMap { url in
            guard Self.supportedImageExtensions.contains(url.pathExtension.lowercased()) else {
                return nil
            }
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let date = values?.contentModificationDate ?? values?.creationDate ?? Date.distantPast
            return HistoryVersion(frameID: frameID, filename: url.lastPathComponent, url: url, createdAt: date)
        }
        return versions.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.filename > rhs.filename
        }
    }

    /// Restores a previously archived version into `frames/<frameID>`, archiving the current live frame first.
    @discardableResult
    public func restoreHistory(_ version: HistoryVersion, for frameID: String) throws -> FrameSaveResult {
        let data = try Data(contentsOf: version.url)
        let ext = version.url.pathExtension.isEmpty ? "png" : version.url.pathExtension
        return try saveFrameImage(data, for: frameID, fileExtension: ext)
    }

    /// Copies a user-supplied photo or reference sheet into `references/` and returns its workspace-relative path.
    @discardableResult
    public func importReferenceImage(
        from sourceURL: URL,
        role: ReferenceRole,
        preferredName: String? = nil
    ) throws -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw WorkspaceError.sourceFileNotFound(sourceURL)
        }
        try ensureDirectoriesExist()

        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let filename: String
        switch role {
        case .anchor:
            filename = preferredName ?? "anchor.\(ext)"
        case .characterSheet:
            let base = preferredName ?? sourceURL.deletingPathExtension().lastPathComponent
            let safeBase = Self.sanitizeFilename(base, fallback: "reference")
            filename = "\(safeBase).\(ext)"
        }

        let destination = referencesDirectory.appendingPathComponent(filename)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: sourceURL, to: destination)
        return "references/\(filename)"
    }

    /// Resolves the explicit reference first, then the selected project frame.
    public func resolveAnchorImageURL(for recipe: Recipe) -> URL? {
        resolveExplicitAnchorImageURL(for: recipe)
            ?? resolveAnchorFrameID(for: recipe).flatMap { resolveFrameURL(for: $0) }
    }

    /// Resolves the selected project frame, using the first available recipe frame for legacy projects.
    public func resolveAnchorFrameID(for recipe: Recipe) -> String? {
        storedAnchorFrameID(for: recipe) ?? legacyAnchorFrameID(for: recipe)
    }

    func resolveExplicitAnchorImageURL(for recipe: Recipe) -> URL? {
        guard let path = recipe.references?.anchorImage, !path.isEmpty else { return nil }
        let url = resolveRelativePath(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func legacyAnchorFrameID(for recipe: Recipe) -> String? {
        if let firstID = recipe.keyframes.first?.id, resolveFrameURL(for: firstID) != nil {
            return firstID
        }
        return recipe.keyframes.sorted(by: { $0.time < $1.time })
            .first { resolveFrameURL(for: $0.id) != nil }?.id
    }

    public func defaultOutputHEICURL(for recipe: Recipe) -> URL {
        let safeTitle = Self.sanitizeFilename(recipe.title, fallback: "wallpaper")
        return outputDirectory.appendingPathComponent("\(safeTitle).heic")
    }

    public static func sanitizeFilename(_ raw: String, fallback: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: forbidden)
            .joined(separator: "_")
            .replacingOccurrences(of: " ", with: "_")
        return cleaned.isEmpty ? fallback : cleaned
    }

    // MARK: - Private Helpers

    private func storedAnchorFrameID(for recipe: Recipe) -> String? {
        guard anchorFrameSelectionIsInWorkspace,
              let contents = try? String(contentsOf: anchorFrameSelectionURL, encoding: .utf8) else { return nil }
        let id = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        guard recipe.keyframes.contains(where: { $0.id == id }), resolveFrameURL(for: id) != nil else { return nil }
        return id
    }

    private var anchorFrameSelectionIsInWorkspace: Bool {
        let root = rootURL.resolvingSymlinksInPath().path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return referencesDirectory.resolvingSymlinksInPath().path.hasPrefix(prefix)
            && anchorFrameSelectionURL.resolvingSymlinksInPath().path.hasPrefix(prefix)
    }

    private func rememberAnchorWhenSaving(frameID: String) throws {
        guard let recipe = try? loadRecipe(),
              recipe.keyframes.contains(where: { $0.id == frameID }),
              storedAnchorFrameID(for: recipe) == nil else { return }
        guard anchorFrameSelectionIsInWorkspace else {
            throw WorkspaceError.pathEscapesWorkspace("references/anchor-frame.txt")
        }
        // Pin the choice before publishing a frame that could change the legacy fallback.
        let anchorID = legacyAnchorFrameID(for: recipe) ?? frameID
        try Data("\(anchorID)\n".utf8).write(to: anchorFrameSelectionURL, options: .atomic)
    }

    private func validateSafeID(_ frameID: String) throws {
        guard !frameID.isEmpty,
              !frameID.contains("/"),
              !frameID.contains("\\"),
              !frameID.contains("..") else {
            throw WorkspaceError.invalidFrameID(frameID)
        }
    }

    private func archiveExistingFrame(at existingURL: URL, frameID: String) throws -> URL {
        let fm = FileManager.default
        let frameHistoryDir = historyDirectory.appendingPathComponent(frameID, isDirectory: true)
        try fm.createDirectory(at: frameHistoryDir, withIntermediateDirectories: true)

        let existingCount = (try? fm.contentsOfDirectory(atPath: frameHistoryDir.path).count) ?? 0
        let versionNumber = existingCount + 1
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let ext = existingURL.pathExtension.isEmpty ? "png" : existingURL.pathExtension.lowercased()

        let archiveURL = frameHistoryDir.appendingPathComponent("\(stamp)_v\(versionNumber).\(ext)")
        try fm.copyItem(at: existingURL, to: archiveURL)
        return archiveURL
    }
}
