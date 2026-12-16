import CryptoKit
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
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: RejectHTTPRedirects(), delegateQueue: nil)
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

private final class RejectHTTPRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // The reviewed endpoint is the only recipient of credentials and local image data.
        completionHandler(nil)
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
        try fromData(Data(contentsOf: url), url: url, label: label)
    }

    static func fromData(_ data: Data, url: URL, label: String) -> ReferenceImageInput {
        let ext = url.pathExtension.lowercased()
        let mime: String
        switch ext {
        case "jpg", "jpeg": mime = "image/jpeg"
        case "webp": mime = "image/webp"
        case "heic": mime = "image/heic"
        case "heif": mime = "image/heif"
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
    /// The primary image is the anchor for a new panel and the existing panel for a revision.
    public let primaryImage: ReferenceImageInput
    public var anchorImage: ReferenceImageInput { primaryImage }
    public let continuityAnchor: ReferenceImageInput?
    public let previousImage: ReferenceImageInput?
    public let characterReferences: [ReferenceImageInput]

    public var referenceImages: [ReferenceImageInput] {
        [primaryImage] + [continuityAnchor, previousImage].compactMap { $0 } + characterReferences
    }

    public init(
        prompt: String,
        aspectRatio: String = "16:9",
        imageSize: ImageSizePreset = .k2,
        anchorImage: ReferenceImageInput,
        previousImage: ReferenceImageInput? = nil,
        characterReferences: [ReferenceImageInput] = []
    ) {
        self.init(prompt: prompt, aspectRatio: aspectRatio, imageSize: imageSize, primaryImage: anchorImage,
                  continuityAnchor: nil, previousImage: previousImage, characterReferences: characterReferences)
    }

    public init(
        prompt: String,
        aspectRatio: String,
        imageSize: ImageSizePreset,
        primaryImage: ReferenceImageInput,
        continuityAnchor: ReferenceImageInput?,
        previousImage: ReferenceImageInput?,
        characterReferences: [ReferenceImageInput]
    ) {
        self.prompt = prompt
        self.aspectRatio = aspectRatio
        self.imageSize = imageSize
        self.primaryImage = primaryImage
        self.continuityAnchor = continuityAnchor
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
        case "image/heic": return "heic"
        default: return "png"
        }
    }
}

/// A text-only concept and the visual details that should carry through the storyboard.
public struct CreativeDirection: Codable, Sendable, Hashable {
    public var title: String
    public var summary: String
    public var artStyle: String
    public var characterGuide: String
    public var sceneGuide: String

    public init(title: String, summary: String, artStyle: String, characterGuide: String, sceneGuide: String) {
        self.title = title
        self.summary = summary
        self.artStyle = artStyle
        self.characterGuide = characterGuide
        self.sceneGuide = sceneGuide
    }
}

public struct StoryboardRequest: Sendable, Equatable {
    public let idea: String
    public let mode: WallpaperMode
    public let frameCount: Int
    public let nightStart: TimeOfDay
    public let nightEnd: TimeOfDay
    public let direction: CreativeDirection?
    let requiresExactFrameCount: Bool

    public init(
        idea: String,
        mode: WallpaperMode,
        frameCount: Int? = nil,
        nightStart: TimeOfDay = try! TimeOfDay(hour: 20, minute: 0),
        nightEnd: TimeOfDay = try! TimeOfDay(hour: 8, minute: 0),
        direction: CreativeDirection? = nil
    ) {
        self.idea = idea
        self.mode = mode
        self.frameCount = frameCount ?? (mode == .lighting ? 4 : 12)
        self.nightStart = nightStart
        self.nightEnd = nightEnd
        self.direction = direction
        // In the original one-step flow an omitted count was only a suggestion to the provider.
        self.requiresExactFrameCount = frameCount != nil || direction != nil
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
    static let macOSSafeAreaRule = "Keep focal subjects inside the central safe area. Leave the top 10% clear for the menu bar and notch, bottom 12% clear for the Dock, and rightmost 8% quiet for icons. Allow for the 16:10 crop by keeping key details away from the outer 6% on both sides."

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

        if let guide = recipe.styleBible.characterGuide?.trimmingCharacters(in: .whitespacesAndNewlines),
           !guide.isEmpty {
            sections.append("Locked character design: \(guide)")
        }
        if let guide = recipe.styleBible.sceneGuide?.trimmingCharacters(in: .whitespacesAndNewlines),
           !guide.isEmpty {
            sections.append("Locked scene design: \(guide)")
        }
        if recipe.canvas.safeAreaPreset == "macos-standard" {
            sections.append(macOSSafeAreaRule)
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

    static func composeRevision(
        recipe: Recipe,
        keyframe: KeyframeSpec,
        instruction: String?,
        additionalImages: [ReferenceImageInput]
    ) -> String {
        var sections = [
            "Edit image 1, the existing frame for this storyboard panel. Preserve its framing, camera position, crop, composition, aspect ratio and untouched details.",
        ]
        if !additionalImages.isEmpty {
            let roles = additionalImages.enumerated().map { index, image in
                let role: String
                switch image.label {
                case "anchor": role = "project anchor"
                case "previous_frame": role = "preceding panel"
                default: role = "character reference"
                }
                return "image \(index + 2): \(role)"
            }.joined(separator: ", ")
            sections.append("Use these images only to maintain continuity (\(roles)). Keep image 1 as the composition reference.")
        }
        if recipe.mode == .lighting {
            sections.append("Keep static objects in their exact pixel positions. Refine lighting, color temperature, sky, shadows and ambient illumination.")
        }
        sections.append("Storyboard for this panel:\n" + compose(recipe: recipe, keyframe: keyframe, isAnchor: true))
        if let note = instruction?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            sections.append("Revision for this frame only: \(note)")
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
        approvedFrameIDs: [String]? = nil,
        approvedRecipe: Recipe? = nil,
        approvedImageInputs: GenerationInputReview? = nil,
        redrawInstruction: String? = nil,
        canvasPolicy: GenerationCanvasPolicy = .strict,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil,
        onFrameCompleted: (@Sendable (GeneratedFrameRecord) -> Void)? = nil
    ) async throws -> [GeneratedFrameRecord] {
        let recipe = try workspace.loadRecipe()
        if let approvedRecipe, approvedRecipe != recipe {
            throw ProviderError.invalidResponse("The storyboard changed. Review the generation plan again.")
        }
        let validation = RecipeValidator.validate(recipe, workspace: workspace)
        guard validation.isValid else {
            throw HEICError.invalidRecipe(validation.issues)
        }

        let explicitAnchorURL = try explicitAnchorURL(workspace: workspace, recipe: recipe)
        var anchorFrameID = workspace.resolveAnchorFrameID(for: recipe)
        var anchorURL = explicitAnchorURL ?? anchorFrameID.flatMap { workspace.resolveFrameURL(for: $0) }
        let fillsMissingFrames = targetFrameID == nil && skipExisting
        let targetFrames = try plannedFrames(
            workspace: workspace, recipe: recipe, targetFrameID: targetFrameID, anchorOnly: anchorOnly,
            skipExisting: skipExisting, anchorID: anchorFrameID, explicitAnchor: explicitAnchorURL
        )
        let revisionURL = try targetFrameID.flatMap { try workspace.checkedFrameURL(for: $0) }
        if let approvedFrameIDs, targetFrames.map(\.id) != approvedFrameIDs {
            throw ProviderError.invalidResponse("The set of frames changed. Review the generation plan again.")
        }
        guard !targetFrames.isEmpty else { return [] }

        let canvas = FrameCanvas(workspace: workspace, recipe: recipe)
        try canvas.checkForDrawing()
        var outputSize = canvas.size

        if let approvedImageInputs, approvedImageInputs != (try reviewImageInputs(
            workspace: workspace, recipe: recipe, targetFrameID: targetFrameID, frameIDs: targetFrames.map(\.id)
        )) {
            throw generationInputsChanged()
        }

        var generatedFingerprints: [URL: SHA256.Digest] = [:]
        func readImage(at url: URL, label: String) throws -> ReferenceImageInput {
            let image = try workspace.referenceImageInput(at: url, label: label).checkedForUpload()
            if let approvedImageInputs {
                if let generated = generatedFingerprints[url] {
                    guard generated == GenerationInputReview.fingerprint(image.data) else {
                        throw generationInputsChanged()
                    }
                } else if !approvedImageInputs.contains(image.data, at: url) {
                    throw generationInputsChanged()
                }
            }
            return image
        }
        func previousImage(for id: String, excluding urls: [URL?]) throws -> ReferenceImageInput? {
            guard let previousID = previousFrameID(in: recipe, for: id),
                  let previousURL = try workspace.checkedFrameURL(for: previousID),
                  !urls.contains(previousURL) else { return nil }
            return try readImage(at: previousURL, label: "previous_frame")
        }

        let imageSize = imageSizeOverride ?? recipe.canvas.imageSize ?? .k2
        let characterRefs = try characterReferenceURLs(workspace: workspace, recipe: recipe).map {
            try readImage(at: $0, label: "character_reference")
        }

        var records: [GeneratedFrameRecord] = []
        var cachedAnchor: ReferenceImageInput?

        for (stepIdx, kf) in targetFrames.enumerated() {
            try Task.checkCancellation()
            if fillsMissingFrames, try workspace.checkedFrameURL(for: kf.id) != nil { continue }
            if anchorURL == nil, let existingFrameID = workspace.resolveAnchorFrameID(for: recipe) {
                anchorFrameID = existingFrameID
                anchorURL = workspace.resolveFrameURL(for: existingFrameID)
            }
            onProgress?(stepIdx + 1, targetFrames.count, kf.id)
            if targetFrameID != nil, try workspace.checkedFrameURL(for: kf.id) != revisionURL {
                throw generationInputsChanged()
            }

            let generated: GeneratedImage
            let operationMode: String
            let redrawsAnchor = explicitAnchorURL == nil && anchorFrameID == kf.id
            var revisionInput: ReferenceImageInput?

            if let revisionURL {
                let primary = try readImage(at: revisionURL, label: "existing_frame")
                revisionInput = primary
                // Different paths can contain the same image. Send it once, in role priority order.
                var seen = Set([primary.data])
                func unique(_ image: ReferenceImageInput?) -> ReferenceImageInput? {
                    guard let image, seen.insert(image.data).inserted else { return nil }
                    return image
                }
                let continuityAnchor = try anchorURL.flatMap { url -> ReferenceImageInput? in
                    guard url != revisionURL else { return nil }
                    return try unique(readImage(at: url, label: "anchor"))
                }
                let previous = try unique(previousImage(for: kf.id, excluding: [revisionURL, anchorURL]))
                let characters = characterRefs.compactMap(unique)
                let prompt = PromptComposer.composeRevision(
                    recipe: recipe, keyframe: kf, instruction: redrawInstruction,
                    additionalImages: [continuityAnchor, previous].compactMap { $0 } + characters
                )

                generated = try await provider.editFrame(FrameEditRequest(
                    prompt: prompt, aspectRatio: recipe.canvas.aspectRatio, imageSize: imageSize,
                    primaryImage: primary, continuityAnchor: continuityAnchor,
                    previousImage: previous, characterReferences: characters
                ))
                operationMode = "edit_existing_frame"
            } else if let anchorURL, !redrawsAnchor {
                let anchorInput = try cachedAnchor ?? readImage(at: anchorURL, label: "anchor")
                cachedAnchor = anchorInput
                let prevInput = try previousImage(for: kf.id, excluding: [anchorURL])

                generated = try await provider.editFrame(FrameEditRequest(
                    prompt: PromptComposer.compose(recipe: recipe, keyframe: kf, isAnchor: false),
                    aspectRatio: recipe.canvas.aspectRatio,
                    imageSize: imageSize,
                    anchorImage: anchorInput,
                    previousImage: prevInput,
                    characterReferences: characterRefs
                ))
                operationMode = prevInput == nil ? "edit_from_anchor" : "edit_from_anchor_and_prev"
            } else {
                generated = try await provider.generateAnchor(AnchorGenerationRequest(
                    prompt: PromptComposer.compose(recipe: recipe, keyframe: kf, isAnchor: true),
                    aspectRatio: recipe.canvas.aspectRatio,
                    imageSize: imageSize,
                    referenceImages: characterRefs
                ))
                operationMode = "anchor"
            }

            try Task.checkCancellation()
            if fillsMissingFrames, try workspace.checkedFrameURL(for: kf.id) != nil { continue }
            if targetFrameID != nil {
                guard try workspace.checkedFrameURL(for: kf.id) == revisionURL else { throw generationInputsChanged() }
                if let revisionURL, let revisionInput {
                    let current = try workspace.referenceImageInput(at: revisionURL, label: revisionInput.label)
                    guard current.data == revisionInput.data else { throw generationInputsChanged() }
                }
                if let approvedRecipe, try workspace.loadRecipe() != approvedRecipe {
                    throw ProviderError.invalidResponse("The storyboard changed. Review the generation plan again.")
                }
            }
            let prepared = try canvasPolicy.prepare(generated, for: kf.id, workspace: workspace, target: &outputSize)
            try Task.checkCancellation()
            let saved = try workspace.saveFrameImage(
                prepared.data,
                for: kf.id,
                fileExtension: prepared.preferredFileExtension
            )
            if approvedImageInputs != nil {
                generatedFingerprints[saved.frameURL] = GenerationInputReview.fingerprint(prepared.data)
            }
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
