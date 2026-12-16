import Darwin
import Foundation

public struct InvalidRecipeDestination: LocalizedError, Sendable {
    public var errorDescription: String? {
        "Choose a separate .json file for sharing. The active project.json and its links cannot be replaced."
    }
}

extension ProjectWorkspace {
    /// The app may have unsaved edits. CLI callers export the recipe currently on disk.
    @discardableResult
    public func exportSharedRecipe(_ current: Recipe? = nil, to destination: URL) throws -> Recipe {
        guard destination.isFileURL, destination.pathExtension.lowercased() == "json" else {
            throw InvalidRecipeDestination()
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Compare filesystem identities, including case aliases, linked parent directories
        // and hard links. Do not replace a symbolic link, even if its target is missing.
        var source = stat()
        guard stat(recipeURL.path, &source) == 0 else { throw WorkspaceError.recipeNotFound(recipeURL) }
        var target = stat()
        if lstat(destination.path, &target) == 0 {
            guard (target.st_mode & S_IFMT) == S_IFREG,
                  target.st_dev != source.st_dev || target.st_ino != source.st_ino else {
                throw InvalidRecipeDestination()
            }
        } else if errno != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let copy = try (current ?? loadRecipe()).exportSanitized()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(copy)
        data.append(0x0A)
        try data.write(to: destination, options: .atomic)
        return copy
    }
}
