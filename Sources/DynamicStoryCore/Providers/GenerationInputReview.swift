import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GenerationInputKind: String, Codable, CaseIterable, Hashable, Sendable {
    case existingFrame
    case anchor
    case previousFrame
    case characterReference
}

/// The types of images that can be sent and the local file versions present at review time.
public struct GenerationInputReview: Equatable, Sendable {
    public let kinds: [GenerationInputKind]
    fileprivate let files: [URL: SHA256.Digest]
    /// Local review only. Never include project paths in requests.
    public let relativeFiles: [String]
    public var fileDigest: String {
        var hash = SHA256()
        for file in files.keys.sorted(by: { $0.path < $1.path }) {
            if let fingerprint = files[file] { hash.update(data: Data(fingerprint)) }
        }
        return Data(hash.finalize()).base64EncodedString()
    }

    static func fingerprint(_ data: Data) -> SHA256.Digest {
        SHA256.hash(data: data)
    }

    func contains(_ data: Data, at url: URL) -> Bool {
        files[url] == Self.fingerprint(data)
    }
}

extension GenerationOrchestrator {
    public static func plannedFrameIDs(
        workspace: ProjectWorkspace,
        recipe: Recipe,
        targetFrameID: String? = nil,
        anchorOnly: Bool = false,
        skipExisting: Bool = true
    ) throws -> [String] {
        let explicitAnchor = try explicitAnchorURL(workspace: workspace, recipe: recipe)
        let anchorID = workspace.resolveAnchorFrameID(for: recipe)
        return try plannedFrames(
            workspace: workspace, recipe: recipe, targetFrameID: targetFrameID,
            anchorOnly: anchorOnly, skipExisting: skipExisting, anchorID: anchorID, explicitAnchor: explicitAnchor
        ).map(\.id)
    }

    static func plannedFrames(
        workspace: ProjectWorkspace,
        recipe: Recipe,
        targetFrameID: String?,
        anchorOnly: Bool,
        skipExisting: Bool,
        anchorID: String?,
        explicitAnchor: URL?
    ) throws -> [KeyframeSpec] {
        if let targetFrameID {
            guard let frame = recipe.keyframes.first(where: { $0.id == targetFrameID }) else {
                throw WorkspaceError.frameNotFound(targetFrameID)
            }
            return [frame]
        }

        let frames: [KeyframeSpec]
        let existingAnchor = recipe.keyframes.first { $0.id == anchorID }
        if anchorOnly {
            guard let frame = existingAnchor ?? recipe.keyframes.first else { throw WorkspaceError.frameNotFound("empty") }
            frames = [frame]
        } else if !skipExisting, explicitAnchor == nil, let existingAnchor {
            // Rebuild the selected anchor first so every dependent edit sees its new version.
            frames = [existingAnchor] + recipe.keyframes.filter { $0.id != existingAnchor.id }
        } else {
            frames = recipe.keyframes
        }
        return try skipExisting ? frames.filter { try workspace.checkedFrameURL(for: $0.id) == nil } : frames
    }

    public static func reviewImageInputs(
        workspace: ProjectWorkspace,
        recipe: Recipe,
        targetFrameID: String?,
        frameIDs: [String]
    ) throws -> GenerationInputReview {
        let explicitAnchor = try explicitAnchorURL(workspace: workspace, recipe: recipe)
        let anchorID = workspace.resolveAnchorFrameID(for: recipe)
        let anchorURL = explicitAnchor ?? anchorID.flatMap { workspace.resolveFrameURL(for: $0) }
        let characterURLs = try characterReferenceURLs(workspace: workspace, recipe: recipe)
        var files: [URL: SHA256.Digest] = [:]
        var kinds: Set<GenerationInputKind> = []
        var plannedEarlierFrames: Set<String> = []

        func add(_ url: URL, as kind: GenerationInputKind) throws {
            kinds.insert(kind)
            if files[url] == nil {
                let image = try workspace.referenceImageInput(at: url, label: "").checkedForUpload()
                files[url] = GenerationInputReview.fingerprint(image.data)
            }
        }

        for id in frameIDs {
            let revisionURL = try targetFrameID == id ? workspace.checkedFrameURL(for: id) : nil
            let redrawsAnchor = explicitAnchor == nil && anchorID == id
            if let revisionURL {
                try add(revisionURL, as: .existingFrame)
            }
            if !redrawsAnchor || revisionURL != nil {
                if let anchorURL, anchorURL != revisionURL {
                    try add(anchorURL, as: .anchor)
                } else if anchorURL == nil, !plannedEarlierFrames.isEmpty {
                    kinds.insert(.anchor)
                }
                if revisionURL != nil || anchorURL != nil || !plannedEarlierFrames.isEmpty,
                   let previousID = previousFrameID(in: recipe, for: id) {
                    if plannedEarlierFrames.contains(previousID) {
                        if previousID != anchorID { kinds.insert(.previousFrame) }
                    } else if let url = try workspace.checkedFrameURL(for: previousID),
                              url != anchorURL, url != revisionURL {
                        try add(url, as: .previousFrame)
                    }
                }
            }
            plannedEarlierFrames.insert(id)
        }
        if !frameIDs.isEmpty {
            for url in characterURLs {
                try add(url, as: .characterReference)
            }
        }
        let rootCount = workspace.rootURL.pathComponents.count
        let paths = files.keys.map { $0.pathComponents.dropFirst(rootCount).joined(separator: "/") }.sorted()
        return GenerationInputReview(kinds: GenerationInputKind.allCases.filter(kinds.contains),
                                     files: files, relativeFiles: paths)
    }

    static func explicitAnchorURL(workspace: ProjectWorkspace, recipe: Recipe) throws -> URL? {
        guard let path = recipe.references?.anchorImage, !path.isEmpty else { return nil }
        guard let image = try workspace.resolveReferenceImageURL(path) else {
            throw ProviderError.invalidResponse("The anchor reference is missing. Replace or remove it before drawing.")
        }
        return image
    }

    static func characterReferenceURLs(workspace: ProjectWorkspace, recipe: Recipe) throws -> [URL] {
        try (recipe.references?.characterSheets ?? []).map { path in
            guard let image = try workspace.resolveReferenceImageURL(path) else {
                throw ProviderError.invalidResponse("A character reference is missing. Replace or remove it before drawing.")
            }
            return image
        }
    }

    static func previousFrameID(in recipe: Recipe, for id: String) -> String? {
        guard let index = recipe.keyframes.firstIndex(where: { $0.id == id }), index > 0,
              recipe.keyframes[index].reference == .anchorAndPrevious else { return nil }
        return recipe.keyframes[index - 1].id
    }

    static func generationInputsChanged() -> ProviderError {
        .invalidResponse("The project images changed. Review the generation plan again.")
    }
}

extension ReferenceImageInput {
    /// An extension alone does not establish that an attachment is an image.
    func checkedForUpload() throws -> Self {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let id = CGImageSourceGetType(source) as String?, let type = UTType(id),
              [.png, .jpeg, .webP, .heic].contains(type), let mime = type.preferredMIMEType,
              ImageCodec.displaySize(of: source) != nil,
              CGImageSourceGetStatus(source) == .statusComplete else {
            throw ProviderError.invalidResponse("An input is not a readable PNG, JPEG, WebP, or HEIC image. Replace it before drawing.")
        }
        return Self(data: data, mimeType: mime, label: label)
    }
}
