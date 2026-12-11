import Foundation

public enum ValidationSeverity: String, Sendable, Hashable, Codable {
    case error
    case warning
}

public struct ValidationIssue: Sendable, Hashable, Codable {
    public let severity: ValidationSeverity
    public let code: String
    public let fieldPath: String
    public let message: String
    public let hint: String?

    public init(
        severity: ValidationSeverity,
        code: String,
        fieldPath: String,
        message: String,
        hint: String? = nil
    ) {
        self.severity = severity
        self.code = code
        self.fieldPath = fieldPath
        self.message = message
        self.hint = hint
    }
}

public struct ValidationReport: Sendable, Hashable, Codable {
    public let isValid: Bool
    public let issues: [ValidationIssue]
    public let keyframeCount: Int
    public let existingFrameFiles: Int?

    public init(
        isValid: Bool,
        issues: [ValidationIssue],
        keyframeCount: Int,
        existingFrameFiles: Int? = nil
    ) {
        self.isValid = isValid
        self.issues = issues
        self.keyframeCount = keyframeCount
        self.existingFrameFiles = existingFrameFiles
    }
}

public enum RecipeValidator {
    private static let allowedFrameIDCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"
    )

    public static func validate(
        _ recipe: Recipe,
        workspace: ProjectWorkspace? = nil
    ) -> ValidationReport {
        var issues: [ValidationIssue] = []

        if recipe.schemaVersion != DynamicStoryCore.supportedRecipeSchemaVersion {
            issues.append(ValidationIssue(
                severity: .error,
                code: "UNSUPPORTED_SCHEMA_VERSION",
                fieldPath: "schemaVersion",
                message: "Unsupported schemaVersion \(recipe.schemaVersion); expected \(DynamicStoryCore.supportedRecipeSchemaVersion).",
                hint: "Set schemaVersion to \(DynamicStoryCore.supportedRecipeSchemaVersion)."
            ))
        }

        if recipe.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(ValidationIssue(
                severity: .error,
                code: "EMPTY_TITLE",
                fieldPath: "title",
                message: "Recipe title cannot be empty.",
                hint: "Provide a concise project title."
            ))
        }

        if recipe.styleBible.artStyle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(ValidationIssue(
                severity: .warning,
                code: "EMPTY_ART_STYLE",
                fieldPath: "styleBible.artStyle",
                message: "styleBible.artStyle is empty; generated frames may lack visual consistency.",
                hint: "Describe the target art style, medium, and lighting texture."
            ))
        }

        if recipe.canvas.aspectRatio != "16:9" {
            issues.append(ValidationIssue(
                severity: .warning,
                code: "NON_STANDARD_ASPECT_RATIO",
                fieldPath: "canvas.aspectRatio",
                message: "Canvas aspectRatio is '\(recipe.canvas.aspectRatio)'; v1.0 standard is '16:9' with 16:10 safe-area guides.",
                hint: "Use '16:9' unless you intentionally target a custom display ratio."
            ))
        }

        if recipe.keyframes.isEmpty {
            issues.append(ValidationIssue(
                severity: .error,
                code: "EMPTY_KEYFRAMES",
                fieldPath: "keyframes",
                message: "At least one keyframe is required.",
                hint: "Add keyframes or initialize from a template via `dsw init`."
            ))
        }

        switch recipe.mode {
        case .lighting:
            if recipe.keyframes.count < 2 {
                issues.append(ValidationIssue(
                    severity: .error,
                    code: "TOO_FEW_LIGHTING_KEYFRAMES",
                    fieldPath: "keyframes",
                    message: "Lighting mode requires at least 2 keyframes to interpolate across the day.",
                    hint: "Define 4 to 8 keyframes (e.g. morning, day, evening, night)."
                ))
            } else if recipe.keyframes.count > 12 {
                issues.append(ValidationIssue(
                    severity: .warning,
                    code: "MANY_LIGHTING_KEYFRAMES",
                    fieldPath: "keyframes",
                    message: "Lighting mode has \(recipe.keyframes.count) keyframes; 4-8 keyframes is recommended to reduce API cost and drift risk.",
                    hint: "Consider reducing keyframes or switching to comic mode."
                ))
            }
            if recipe.schedule.targetFrameCount < recipe.keyframes.count {
                issues.append(ValidationIssue(
                    severity: .error,
                    code: "INVALID_TARGET_FRAME_COUNT",
                    fieldPath: "schedule.targetFrameCount",
                    message: "targetFrameCount (\(recipe.schedule.targetFrameCount)) must be >= keyframes.count (\(recipe.keyframes.count)).",
                    hint: "Set targetFrameCount to 24 or 48 for smooth lighting transitions."
                ))
            } else if recipe.schedule.targetFrameCount > 96 {
                issues.append(ValidationIssue(
                    severity: .warning,
                    code: "HIGH_TARGET_FRAME_COUNT",
                    fieldPath: "schedule.targetFrameCount",
                    message: "targetFrameCount (\(recipe.schedule.targetFrameCount)) will produce a very large HEIC file.",
                    hint: "24 or 48 frames is usually sufficient for macOS dynamic wallpapers."
                ))
            }

        case .comic:
            if recipe.schedule.targetFrameCount != recipe.keyframes.count {
                issues.append(ValidationIssue(
                    severity: .error,
                    code: "COMIC_FRAME_COUNT_MISMATCH",
                    fieldPath: "schedule.targetFrameCount",
                    message: "Comic mode prohibits frame blending, so schedule.targetFrameCount (\(recipe.schedule.targetFrameCount)) must equal keyframes.count (\(recipe.keyframes.count)).",
                    hint: "Set schedule.targetFrameCount to \(recipe.keyframes.count)."
                ))
            }
        }

        var seenIDs = Set<String>()
        var seenTimes = Set<TimeOfDay>()

        for (index, frame) in recipe.keyframes.enumerated() {
            let prefix = "keyframes[\(index)]"
            if frame.id.isEmpty || frame.id.unicodeScalars.contains(where: { !allowedFrameIDCharacters.contains($0) }) {
                issues.append(ValidationIssue(
                    severity: .error,
                    code: "INVALID_KEYFRAME_ID",
                    fieldPath: "\(prefix).id",
                    message: "Keyframe id '\(frame.id)' must be non-empty and contain only ASCII letters, digits, '_' or '-'.",
                    hint: "Rename id to a filesystem-safe identifier such as 'k01'."
                ))
            }
            if !seenIDs.insert(frame.id).inserted {
                issues.append(ValidationIssue(
                    severity: .error,
                    code: "DUPLICATE_KEYFRAME_ID",
                    fieldPath: "\(prefix).id",
                    message: "Duplicate keyframe id '\(frame.id)'.",
                    hint: "Ensure every keyframe has a unique id."
                ))
            }
            if !seenTimes.insert(frame.time).inserted {
                issues.append(ValidationIssue(
                    severity: .error,
                    code: "DUPLICATE_KEYFRAME_TIME",
                    fieldPath: "\(prefix).time",
                    message: "Duplicate keyframe time '\(frame.time.formatted)'.",
                    hint: "Assign distinct HH:MM timestamps to each keyframe."
                ))
            }
            if frame.light.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
               frame.action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
               (frame.promptOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                issues.append(ValidationIssue(
                    severity: .warning,
                    code: "EMPTY_KEYFRAME_DESCRIPTION",
                    fieldPath: prefix,
                    message: "Keyframe '\(frame.id)' has no light, action, or promptOverride description.",
                    hint: "Add lighting/action notes unless you supply frames externally via BYO-Images."
                ))
            }
        }

        var existingCount: Int?
        if let workspace {
            var count = 0
            for frame in recipe.keyframes where workspace.resolveFrameURL(for: frame.id) != nil {
                count += 1
            }
            existingCount = count

            if let anchorRel = recipe.references?.anchorImage, !anchorRel.isEmpty {
                let anchorURL = workspace.resolveRelativePath(anchorRel)
                if !FileManager.default.fileExists(atPath: anchorURL.path) {
                    issues.append(ValidationIssue(
                        severity: .warning,
                        code: "MISSING_ANCHOR_REFERENCE",
                        fieldPath: "references.anchorImage",
                        message: "Reference anchor image '\(anchorRel)' does not exist on disk.",
                        hint: "Import the reference image into references/ or clear references.anchorImage."
                    ))
                }
            }
            for (idx, sheetRel) in (recipe.references?.characterSheets ?? []).enumerated() {
                let sheetURL = workspace.resolveRelativePath(sheetRel)
                if !FileManager.default.fileExists(atPath: sheetURL.path) {
                    issues.append(ValidationIssue(
                        severity: .warning,
                        code: "MISSING_CHARACTER_SHEET",
                        fieldPath: "references.characterSheets[\(idx)]",
                        message: "Character reference '\(sheetRel)' does not exist on disk.",
                        hint: "Ensure the referenced file exists inside the project workspace."
                    ))
                }
            }
        }

        let hasError = issues.contains { $0.severity == .error }
        return ValidationReport(
            isValid: !hasError,
            issues: issues,
            keyframeCount: recipe.keyframes.count,
            existingFrameFiles: existingCount
        )
    }
}
