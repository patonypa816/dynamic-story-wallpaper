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
            // IDs become filenames. Case-only differences alias one image on common macOS volumes.
            if !seenIDs.insert(frame.id.lowercased()).inserted {
                issues.append(ValidationIssue(
                    severity: .error,
                    code: "DUPLICATE_KEYFRAME_ID",
                    fieldPath: "\(prefix).id",
                    message: "Duplicate keyframe id '\(frame.id)'.",
                    hint: "Give every keyframe a unique id, even when ignoring letter case."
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

        if recipe.providers != nil {
            issues.append(ValidationIssue(
                severity: .warning,
                code: "LEGACY_PROVIDER_SETTINGS",
                fieldPath: "providers",
                message: "Legacy service settings are ignored. Configure services and keys locally.",
                hint: "Use App settings or explicit CLI options. Re-save old storyteller and custom keys for their address."
            ))
        }

        var existingCount: Int?
        if let workspace {
            var count = 0
            for (index, frame) in recipe.keyframes.enumerated() {
                do {
                    if try workspace.checkedFrameURL(for: frame.id) != nil { count += 1 }
                } catch WorkspaceError.invalidFrameID {
                    continue // Already reported by the frame ID check.
                } catch {
                    issues.append(ValidationIssue(
                        severity: .error, code: "UNSAFE_FRAME_PATH", fieldPath: "keyframes[\(index)].id",
                        message: "Frame images must be readable regular files in this project, without links."
                    ))
                }
            }
            existingCount = count
            if !issues.contains(where: { $0.severity == .error }) {
                let canvas = FrameCanvas(workspace: workspace, recipe: recipe)
                for id in canvas.unreadable {
                    issues.append(ValidationIssue(
                        severity: .warning, code: "UNREADABLE_FRAME", fieldPath: "frames/\(id)",
                        message: "Replace unreadable image \(id) before drawing or exporting."
                    ))
                }
                for id in canvas.conflicts {
                    guard let actual = canvas.dimensions[id], let expected = canvas.size else { continue }
                    issues.append(ValidationIssue(
                        severity: .warning, code: "FRAME_SIZE_MISMATCH", fieldPath: "frames/\(id)",
                        message: "Frame \(id) is \(actual). This project requires \(expected).",
                        hint: "Use Export in the app to fit mismatched images or replace them before drawing or packing."
                    ))
                }
            }
        }

        func validateReference(_ path: String, field: String, missingCode: String) {
            do {
                guard ProjectWorkspace.isRelativeImagePath(path) else {
                    throw WorkspaceError.pathEscapesWorkspace(path)
                }
                if let workspace, try workspace.resolveReferenceImageURL(path) == nil {
                    issues.append(ValidationIssue(
                        severity: .warning, code: missingCode, fieldPath: field,
                        message: "This reference image is missing.",
                        hint: "Import it into references/ or clear the reference."
                    ))
                }
            } catch {
                issues.append(ValidationIssue(
                    severity: .error, code: "UNSAFE_REFERENCE_PATH", fieldPath: field,
                    message: "Use a readable project-relative image file without links or parent-directory paths.",
                    hint: "Import a PNG, JPEG, WebP or HEIC file into references/."
                ))
            }
        }
        if let path = recipe.references?.anchorImage, !path.isEmpty {
            validateReference(path, field: "references.anchorImage", missingCode: "MISSING_ANCHOR_REFERENCE")
        }
        for (index, path) in (recipe.references?.characterSheets ?? []).enumerated() {
            validateReference(path, field: "references.characterSheets[\(index)]", missingCode: "MISSING_CHARACTER_SHEET")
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
