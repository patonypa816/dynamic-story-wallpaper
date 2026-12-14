import Foundation

public struct HTTPResponseData: Sendable {
    public let statusCode: Int
    public let body: Data
    public let headers: [String: String]

    public init(statusCode: Int, body: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.body = body
        self.headers = headers
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponseData
}

public struct URLSessionHTTPTransport: HTTPTransport {
    public let timeoutInterval: TimeInterval

    public init(timeoutInterval: TimeInterval = 300) {
        self.timeoutInterval = timeoutInterval
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponseData {
        var req = request
        req.timeoutInterval = timeoutInterval
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutInterval
        config.timeoutIntervalForResource = timeoutInterval
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse("Non-HTTP response received.")
        }
        var headers: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            headers[String(describing: k)] = String(describing: v)
        }
        return HTTPResponseData(statusCode: http.statusCode, body: data, headers: headers)
    }
}

public struct ReferenceImageInput: Sendable {
    public let data: Data
    public let mimeType: String
    public let label: String

    public init(data: Data, mimeType: String, label: String) {
        self.data = data
        self.mimeType = mimeType
        self.label = label
    }

    public static func fromFile(url: URL, label: String) throws -> ReferenceImageInput {
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        let mime: String
        switch ext {
        case "jpg", "jpeg": mime = "image/jpeg"
        case "webp": mime = "image/webp"
        default: mime = "image/png"
        }
        return ReferenceImageInput(data: data, mimeType: mime, label: label)
    }
}

public struct AnchorGenerationRequest: Sendable {
    public let prompt: String
    public let aspectRatio: String
    public let imageSize: ImageSizePreset
    public let referenceImages: [ReferenceImageInput]

    public init(
        prompt: String,
        aspectRatio: String = "16:9",
        imageSize: ImageSizePreset = .k2,
        referenceImages: [ReferenceImageInput] = []
    ) {
        self.prompt = prompt
        self.aspectRatio = aspectRatio
        self.imageSize = imageSize
        self.referenceImages = referenceImages
    }
}

public struct FrameEditRequest: Sendable {
    public let prompt: String
    public let aspectRatio: String
    public let imageSize: ImageSizePreset
    public let anchorImage: ReferenceImageInput
    public let previousImage: ReferenceImageInput?
    public let characterReferences: [ReferenceImageInput]

    public init(
        prompt: String,
        aspectRatio: String = "16:9",
        imageSize: ImageSizePreset = .k2,
        anchorImage: ReferenceImageInput,
        previousImage: ReferenceImageInput? = nil,
        characterReferences: [ReferenceImageInput] = []
    ) {
        self.prompt = prompt
        self.aspectRatio = aspectRatio
        self.imageSize = imageSize
        self.anchorImage = anchorImage
        self.previousImage = previousImage
        self.characterReferences = characterReferences
    }
}

public struct GeneratedImage: Sendable {
    public let data: Data
    public let mimeType: String
    public let textNote: String?

    public init(data: Data, mimeType: String, textNote: String? = nil) {
        self.data = data
        self.mimeType = mimeType
        self.textNote = textNote
    }

    public var preferredFileExtension: String {
        switch mimeType.lowercased() {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/webp": return "webp"
        default: return "png"
        }
    }
}

public struct StoryboardRequest: Sendable {
    public let idea: String
    public let mode: WallpaperMode
    public let frameCount: Int
    public let nightStart: TimeOfDay
    public let nightEnd: TimeOfDay

    public init(
        idea: String,
        mode: WallpaperMode,
        frameCount: Int? = nil,
        nightStart: TimeOfDay = try! TimeOfDay(hour: 20, minute: 0),
        nightEnd: TimeOfDay = try! TimeOfDay(hour: 8, minute: 0)
    ) {
        self.idea = idea
        self.mode = mode
        self.frameCount = frameCount ?? (mode == .lighting ? 4 : 12)
        self.nightStart = nightStart
        self.nightEnd = nightEnd
    }
}

public protocol ImageEditProvider: Sendable {
    var identifier: String { get }
    func generateAnchor(_ request: AnchorGenerationRequest) async throws -> GeneratedImage
    func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage
}

public protocol StorytellerProvider: Sendable {
    var identifier: String { get }
    func generateRecipeDraft(_ request: StoryboardRequest) async throws -> Recipe
}

public enum ProviderError: Error, LocalizedError, Sendable {
    case invalidEndpoint(String)
    case httpError(statusCode: Int, message: String, hint: String?)
    case invalidResponse(String)
    case noImageReturned(String?)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let url):
            return "Invalid provider endpoint URL: \(url)"
        case .httpError(let code, let message, let hint):
            if let hint {
                return "Provider HTTP \(code): \(message) (Hint: \(hint))"
            }
            return "Provider HTTP \(code): \(message)"
        case .invalidResponse(let detail):
            return "Failed to parse provider response: \(detail)"
        case .noImageReturned(let note):
            if let note, !note.isEmpty {
                return "Provider returned no image data. Model note: \(note)"
            }
            return "Provider returned no image data."
        }
    }
}

/// Composes consistent, safe-area-aware prompts from a Recipe and KeyframeSpec.
public enum PromptComposer {
    public static func compose(
        recipe: Recipe,
        keyframe: KeyframeSpec,
        isAnchor: Bool
    ) -> String {
        if let override = keyframe.promptOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }

        var sections: [String] = []
        sections.append("Create a \(recipe.canvas.aspectRatio) macOS desktop wallpaper frame (no text, no watermark, no UI chrome).")
        sections.append("Art style: \(recipe.styleBible.artStyle).")

        if !recipe.styleBible.lockedElements.isEmpty {
            let locked = recipe.styleBible.lockedElements.joined(separator: "; ")
            sections.append("Locked visual elements: \(locked).")
        }

        if !recipe.styleBible.safeAreaRule.isEmpty {
            sections.append("Composition & macOS safe area rule: \(recipe.styleBible.safeAreaRule).")
        }

        sections.append("Time of day: \(keyframe.time.formatted).")
        if !keyframe.light.isEmpty {
            sections.append("Lighting & atmosphere: \(keyframe.light).")
        }
        if !keyframe.action.isEmpty {
            sections.append("Scene / action: \(keyframe.action).")
        }

        if !isAnchor {
            switch recipe.mode {
            case .lighting:
                sections.append("CRITICAL ALIGNMENT RULE: Match the exact camera position, lens focal length, horizon line, and pixel layout of the anchor reference image. Do NOT shift, zoom, crop, or move static objects; change ONLY lighting, color temperature, sky, shadows, and ambient illumination.")
            case .comic:
                sections.append("CONSISTENCY RULE: Keep the exact same room/environment geometry, camera angle, art medium, and character appearance from the reference images. Only advance the character's pose, action, and time-of-day lighting according to this panel.")
            }
        }

        return sections.joined(separator: "\n")
    }
}

public struct GeneratedFrameRecord: Sendable, Hashable, Codable {
    public let frameID: String
    public let outputPath: String
    public let archivedPreviousPath: String?
    public let mode: String

    public init(frameID: String, outputPath: String, archivedPreviousPath: String?, mode: String) {
        self.frameID = frameID
        self.outputPath = outputPath
        self.archivedPreviousPath = archivedPreviousPath
        self.mode = mode
    }
}

/// Coordinates anchor generation, batch generation, and single-frame rework on a ProjectWorkspace.
public enum GenerationOrchestrator {
    public static func generate(
        workspace: ProjectWorkspace,
        provider: any ImageEditProvider,
        targetFrameID: String? = nil,
        anchorOnly: Bool = false,
        skipExisting: Bool = true,
        imageSizeOverride: ImageSizePreset? = nil,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil,
        onFrameCompleted: (@Sendable (GeneratedFrameRecord) -> Void)? = nil
    ) async throws -> [GeneratedFrameRecord] {
        let recipe = try workspace.loadRecipe()
        let validation = RecipeValidator.validate(recipe, workspace: workspace)
        guard validation.isValid else {
            throw HEICError.invalidRecipe(validation.issues)
        }

        let explicitAnchorURL = workspace.resolveExplicitAnchorImageURL(for: recipe)
        var anchorFrameID = workspace.resolveAnchorFrameID(for: recipe)
        var anchorURL = explicitAnchorURL ?? anchorFrameID.flatMap { workspace.resolveFrameURL(for: $0) }

        let fillsMissingFrames = targetFrameID == nil && skipExisting
        let plannedFrames: [KeyframeSpec]
        if let targetFrameID {
            guard let match = recipe.keyframes.first(where: { $0.id == targetFrameID }) else {
                throw WorkspaceError.frameNotFound(targetFrameID)
            }
            plannedFrames = [match]
        } else if anchorOnly {
            guard let frame = recipe.keyframes.first(where: { $0.id == anchorFrameID }) ?? recipe.keyframes.first else {
                throw WorkspaceError.frameNotFound("empty")
            }
            plannedFrames = [frame]
        } else if !skipExisting, explicitAnchorURL == nil,
                  let anchorFrame = recipe.keyframes.first(where: { $0.id == anchorFrameID }) {
            // Rebuild the selected anchor first so every dependent edit sees its new version.
            plannedFrames = [anchorFrame] + recipe.keyframes.filter { $0.id != anchorFrame.id }
        } else {
            plannedFrames = recipe.keyframes
        }
        let targetFrames = fillsMissingFrames
            ? plannedFrames.filter { workspace.resolveFrameURL(for: $0.id) == nil }
            : plannedFrames
        guard !targetFrames.isEmpty else { return [] }

        let imageSize = imageSizeOverride ?? recipe.canvas.imageSize ?? .k2
        let characterRefs: [ReferenceImageInput] = try (recipe.references?.characterSheets ?? []).compactMap { rel in
            let url = workspace.resolveRelativePath(rel)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try ReferenceImageInput.fromFile(url: url, label: "character_reference")
        }

        var records: [GeneratedFrameRecord] = []
        var cachedAnchor: ReferenceImageInput?

        for (stepIdx, kf) in targetFrames.enumerated() {
            try Task.checkCancellation()
            if fillsMissingFrames, workspace.resolveFrameURL(for: kf.id) != nil { continue }
            if anchorURL == nil, let existingFrameID = workspace.resolveAnchorFrameID(for: recipe) {
                anchorFrameID = existingFrameID
                anchorURL = workspace.resolveFrameURL(for: existingFrameID)
            }
            onProgress?(stepIdx + 1, targetFrames.count, kf.id)

            let generated: GeneratedImage
            let operationMode: String
            let redrawsAnchor = explicitAnchorURL == nil && anchorFrameID == kf.id

            if let anchorURL, !redrawsAnchor {
                let anchorInput = try cachedAnchor ?? ReferenceImageInput.fromFile(url: anchorURL, label: "anchor")
                cachedAnchor = anchorInput

                var prevInput: ReferenceImageInput?
                if kf.reference == .anchorAndPrevious,
                   let kfPos = recipe.keyframes.firstIndex(where: { $0.id == kf.id }),
                   kfPos > 0 {
                    let prevID = recipe.keyframes[kfPos - 1].id
                    if let prevURL = workspace.resolveFrameURL(for: prevID), prevURL != anchorURL {
                        prevInput = try ReferenceImageInput.fromFile(url: prevURL, label: "previous_frame")
                    }
                }

                let prompt = PromptComposer.compose(recipe: recipe, keyframe: kf, isAnchor: false)
                generated = try await provider.editFrame(FrameEditRequest(
                    prompt: prompt,
                    aspectRatio: recipe.canvas.aspectRatio,
                    imageSize: imageSize,
                    anchorImage: anchorInput,
                    previousImage: prevInput,
                    characterReferences: characterRefs
                ))
                operationMode = prevInput == nil ? "edit_from_anchor" : "edit_from_anchor_and_prev"
            } else {
                let prompt = PromptComposer.compose(recipe: recipe, keyframe: kf, isAnchor: true)
                generated = try await provider.generateAnchor(AnchorGenerationRequest(
                    prompt: prompt,
                    aspectRatio: recipe.canvas.aspectRatio,
                    imageSize: imageSize,
                    referenceImages: characterRefs
                ))
                operationMode = "anchor"
            }

            try Task.checkCancellation()
            if fillsMissingFrames, workspace.resolveFrameURL(for: kf.id) != nil { continue }
            let saved = try workspace.saveFrameImage(
                generated.data,
                for: kf.id,
                fileExtension: generated.preferredFileExtension
            )
            if operationMode == "anchor" {
                anchorFrameID = kf.id
                anchorURL = saved.frameURL
                cachedAnchor = nil
            }
            let record = GeneratedFrameRecord(
                frameID: kf.id,
                outputPath: saved.frameURL.path,
                archivedPreviousPath: saved.archivedPreviousURL?.path,
                mode: operationMode
            )
            records.append(record)
            onFrameCompleted?(record)
        }

        return records
    }
}
