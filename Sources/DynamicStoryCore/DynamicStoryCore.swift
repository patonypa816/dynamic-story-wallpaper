import Foundation

/// Core namespace and build metadata for DynamicStoryCore.
public enum DynamicStoryCore {
    public static let version = "0.9.0-beta.1"
    public static let supportedRecipeSchemaVersion = 1
}

/// Supported dynamic wallpaper rendering pipelines.
public enum WallpaperMode: String, Codable, Sendable, CaseIterable {
    /// Few keyframes + Linear RGB interpolation for smooth lighting transitions.
    case lighting
    /// Independent story panels switched directly on schedule without pixel blending.
    case comic
}
