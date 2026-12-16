import Darwin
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
    case duplicateFrameFiles(String)
    case protectedArtwork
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
        case .duplicateFrameFiles(let id):
            return "Multiple images exist for '\(id)'. Keep one active file for this frame."
        case .protectedArtwork:
            return "Choose a separate export file outside frames/, references/ and history/. Keep project inputs unchanged."
        case .sourceFileNotFound(let url):
            return "Source file not found at \(url.path)."
        case .pathEscapesWorkspace:
            return "Use a regular project file, without symbolic links or parent-directory paths."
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
        try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        for dir in [referencesDirectory, framesDirectory, historyDirectory, previewsDirectory, outputDirectory] {
            try rejectSymbolicLink(dir)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public func loadRecipe() throws -> Recipe {
        guard FileManager.default.fileExists(atPath: recipeURL.path) else {
            throw WorkspaceError.recipeNotFound(recipeURL)
        }
        try rejectSymbolicLink(recipeURL)
        let meta = try recipeURL.resourceValues(forKeys: [.isRegularFileKey, .linkCountKey])
        guard meta.isRegularFile == true, meta.linkCount == 1 else {
            throw WorkspaceError.pathEscapesWorkspace("project.json")
        }
        let data = try Data(contentsOf: recipeURL)
        let decoder = JSONDecoder()
        return try decoder.decode(Recipe.self, from: data)
    }

    public func saveRecipe(_ recipe: Recipe) throws {
        try ensureDirectoriesExist()
        try rejectSymbolicLink(recipeURL)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(recipe)
        data.append(0x0A) // trailing newline for clean Git diffs
        try data.write(to: recipeURL, options: .atomic)
    }

    /// Previews and wallpapers are replaceable. An output must never become a live input by accident.
    public func checkArtworkOutput(_ url: URL, recipe: Recipe) throws {
        try rejectSymbolicLink(url)
        if FileManager.default.fileExists(atPath: url.path) {
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .linkCountKey])
            guard info.isRegularFile == true, info.linkCount == 1 else { throw WorkspaceError.protectedArtwork }
        }
        func canonicalPath(_ file: URL) -> String {
            file.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        }
        let destination = canonicalPath(url)
        for dir in [framesDirectory, referencesDirectory, historyDirectory] {
            let folder = canonicalPath(dir)
            if destination == folder || destination.hasPrefix(folder + "/") { throw WorkspaceError.protectedArtwork }
        }
        // v1 allows references elsewhere in the project, even in previews/ or output/.
        let inputs = (recipe.references?.characterSheets ?? []) + [recipe.references?.anchorImage].compactMap { $0 }
        for path in inputs where Self.isRelativeImagePath(path) {
            if canonicalPath(rootURL.appendingPathComponent(path)) == destination { throw WorkspaceError.protectedArtwork }
        }
    }

    /// Share cached diagnostic badges between the CLI and app. Packing always runs its own checks.
    public func saveQAReport(_ report: QAReport) throws {
        try ensureDirectoriesExist()
        let destination = previewsDirectory.appendingPathComponent("qa-report.json")
        try rejectSymbolicLink(destination)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(to: destination, options: .atomic)
    }

    public func recentQAReport(for recipe: Recipe) -> QAReport? {
        let url = previewsDirectory.appendingPathComponent("qa-report.json")
        do {
            try rejectSymbolicLink(previewsDirectory)
            try rejectSymbolicLink(url)
            let meta = try url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .linkCountKey, .fileSizeKey])
            guard let date = meta.contentModificationDate, meta.isRegularFile == true, meta.linkCount == 1,
                  let size = meta.fileSize, size <= 4_194_304 else { return nil }
            let report = try JSONDecoder().decode(QAReport.self, from: Data(contentsOf: url))
            guard report.mode == recipe.mode, report.anchorFrameID == resolveAnchorFrameID(for: recipe),
                  report.frames.map(\.frameID) == recipe.keyframes.map(\.id) else { return nil }
            for frame in report.frames {
                if let file = try checkedFrameURL(for: frame.frameID) {
                    let values = try file.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
                    guard let modified = values.contentModificationDate, modified <= date,
                          (values.creationDate ?? modified) <= date, frame.status != .missing else { return nil }
                } else if frame.status != .missing { return nil }
            }
            return report
        } catch { return nil }
    }

    /// A missing local image is optional. Unsafe input must fail validation before generation.
    public func resolveReferenceImageURL(_ relativePath: String) throws -> URL? {
        guard let file = try openWorkspaceImage(relativePath) else { return nil }
        try file.close()
        return rootURL.appendingPathComponent(relativePath, isDirectory: false)
    }

    /// Reopen relative to the workspace at upload time. A symlink swap after review must
    /// not turn a previously approved file URL into permission to read an external file.
    public func referenceImageInput(at url: URL, label: String) throws -> ReferenceImageInput {
        let root = rootURL.pathComponents
        guard url.isFileURL, url.pathComponents.starts(with: root) else {
            throw WorkspaceError.pathEscapesWorkspace(label)
        }
        let path = url.pathComponents.dropFirst(root.count).joined(separator: "/")
        guard let file = try openWorkspaceImage(path) else { throw WorkspaceError.sourceFileNotFound(url) }
        defer { try? file.close() }
        let data = try file.readToEnd() ?? Data()
        return ReferenceImageInput.fromData(data, url: url, label: label)
    }

    static func isRelativeImagePath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.contains("\\") && !path.contains(":") && !path.contains("\0")
            && !path.hasPrefix("~") && !components.contains { $0.isEmpty || $0 == "." || $0 == ".." }
            && supportedImageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    private func openWorkspaceImage(_ path: String) throws -> FileHandle? {
        guard Self.isRelativeImagePath(path) else { throw WorkspaceError.pathEscapesWorkspace(path) }
        let root = Darwin.open(rootURL.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw WorkspaceError.recipeNotFound(recipeURL) }
        defer { Darwin.close(root) }
        let fd = openat(root, path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw WorkspaceError.pathEscapesWorkspace(path) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else {
            Darwin.close(fd)
            throw WorkspaceError.pathEscapesWorkspace(path)
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// Resolves `frames/<frameID>.<ext>` across supported image extensions (BYO-Images friendly).
    public func resolveFrameURL(for frameID: String) -> URL? {
        try? checkedFrameURL(for: frameID)
    }

    func checkedFrameURL(for frameID: String) throws -> URL? {
        try validateSafeID(frameID)
        for ext in Self.supportedImageExtensions {
            if let url = try resolveReferenceImageURL("frames/\(frameID).\(ext)") { return url }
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
        guard Self.supportedImageExtensions.contains(ext) else { throw WorkspaceError.pathEscapesWorkspace(ext) }
        let fm = FileManager.default
        let existingURL = try checkedFrameURL(for: frameID)
        let targetURL = framesDirectory.appendingPathComponent("\(frameID).\(ext)")
        let changingExtension = existingURL.map { $0.pathExtension.lowercased() != ext } ?? false
        if changingExtension {
            try rejectSymbolicLink(targetURL)
            guard !fm.fileExists(atPath: targetURL.path) else { throw WorkspaceError.duplicateFrameFiles(frameID) }
        }
        try rememberAnchorWhenSaving(frameID: frameID)

        var archivedURL: URL?
        if let existingURL {
            let archive = try historyURL(for: frameID, fileExtension: existingURL.pathExtension)
            try fm.copyItem(at: existingURL, to: archive)
            archivedURL = archive
        }
        try data.write(to: targetURL, options: .atomic)
        if changingExtension, let existingURL {
            // The new file is durable before we retire the previous extension. If removal
            // fails, roll back this write and keep the pre-existing working file.
            do {
                try fm.removeItem(at: existingURL)
            } catch {
                try fm.removeItem(at: targetURL)
                throw error
            }
        }
        return FrameSaveResult(frameID: frameID, frameURL: targetURL, archivedPreviousURL: archivedURL)
    }

    /// Keep an unmodified generated candidate without changing the live frame or anchor.
    @discardableResult
    func saveCandidate(_ data: Data, for frameID: String, fileExtension: String) throws -> URL {
        try ensureDirectoriesExist()
        let url = try historyURL(for: frameID, fileExtension: fileExtension, candidate: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func listHistory(for frameID: String) throws -> [HistoryVersion] {
        try validateSafeID(frameID)
        let dir = historyDirectory.appendingPathComponent(frameID, isDirectory: true)
        let fm = FileManager.default
        try rejectSymbolicLink(historyDirectory)
        try rejectSymbolicLink(dir)
        guard fm.fileExists(atPath: dir.path) else {
            return []
        }
        let urls = try fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        let versions: [HistoryVersion] = urls.compactMap { url in
            guard (try? resolveReferenceImageURL("history/\(frameID)/\(url.lastPathComponent)")) != nil else {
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

    /// A destructive action is always restricted to a regular image in this project's history.
    public func deleteHistory(_ version: HistoryVersion) throws {
        try validateSafeID(version.frameID)
        let path = "history/\(version.frameID)/\(version.filename)"
        guard !version.filename.contains("/"), let url = try resolveReferenceImageURL(path),
              url.standardizedFileURL == version.url.standardizedFileURL else {
            throw WorkspaceError.pathEscapesWorkspace(path)
        }
        // Never recursively remove a directory, even if a file was swapped after validation.
        let root = Darwin.open(rootURL.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw WorkspaceError.pathEscapesWorkspace(path) }
        defer { Darwin.close(root) }
        let dir = openat(root, "history/\(version.frameID)", O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard dir >= 0 else { throw WorkspaceError.pathEscapesWorkspace(path) }
        defer { Darwin.close(dir) }
        guard unlinkat(dir, version.filename, 0) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Restores a previously archived version into `frames/<frameID>`, archiving the current live frame first.
    @discardableResult
    public func restoreHistory(_ version: HistoryVersion, for frameID: String) throws -> FrameSaveResult {
        try validateSafeID(frameID)
        guard frameID == version.frameID, !version.filename.contains("/"),
              let url = try resolveReferenceImageURL("history/\(frameID)/\(version.filename)") else {
            throw WorkspaceError.frameNotFound(frameID)
        }
        let data = try referenceImageInput(at: url, label: "history").data
        let ext = url.pathExtension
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

        guard !filename.contains("/"), Self.isRelativeImagePath(filename) else {
            throw WorkspaceError.pathEscapesWorkspace(filename)
        }
        let destination = referencesDirectory.appendingPathComponent(filename)
        try rejectSymbolicLink(destination)
        try Data(contentsOf: sourceURL).write(to: destination, options: .atomic)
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
        return try? resolveReferenceImageURL(path)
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

    private func rejectSymbolicLink(_ url: URL) throws {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw WorkspaceError.pathEscapesWorkspace(url.lastPathComponent)
        }
    }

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
        guard !frameID.isEmpty, frameID != ".", !frameID.contains("\0"),
              !frameID.contains("/"),
              !frameID.contains("\\"),
              !frameID.contains("..") else {
            throw WorkspaceError.invalidFrameID(frameID)
        }
    }

    private func historyURL(for frameID: String, fileExtension: String, candidate: Bool = false) throws -> URL {
        try validateSafeID(frameID)
        let ext = fileExtension.lowercased()
        guard Self.supportedImageExtensions.contains(ext) else { throw WorkspaceError.pathEscapesWorkspace(ext) }
        let dir = historyDirectory.appendingPathComponent(frameID, isDirectory: true)
        try rejectSymbolicLink(dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let kind = candidate ? "candidate" : "v"
        return dir.appendingPathComponent("\(stamp)_\(kind)-\(UUID().uuidString).\(ext)")
    }
}
