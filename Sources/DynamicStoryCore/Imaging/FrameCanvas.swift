import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pixel sizes always describe the displayed orientation, including EXIF rotation.
public struct FrameSize: Sendable, Equatable, CustomStringConvertible {
    public let width: Int
    public let height: Int
    public var description: String { "\(width) × \(height)" }

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public static func read(at url: URL) throws -> Self {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let dimensions = ImageCodec.displaySize(of: source) else {
            throw ImagingError.failedToLoadImage(url)
        }
        return dimensions
    }
}

/// Missing images are allowed while drawing. Existing files must agree with the pinned keyframe.
/// An explicitly selected reference is a style input, not the output canvas.
public struct FrameCanvas: Sendable, Equatable {
    public let anchorID: String?
    public let size: FrameSize?
    public let dimensions: [String: FrameSize]
    public let conflicts: [String]
    public let unreadable: [String]
    public let missing: [String]
    public var canDraw: Bool { conflicts.isEmpty && unreadable.isEmpty }
    public var isComplete: Bool { size != nil && canDraw && missing.isEmpty }

    public init(workspace: ProjectWorkspace, recipe: Recipe) {
        let anchor = workspace.resolveAnchorFrameID(for: recipe)
        var sizes = [String: FrameSize]()
        var missing = [String]()
        var unreadable = [String]()
        for frame in recipe.keyframes {
            do {
                if let url = try workspace.checkedFrameURL(for: frame.id) {
                    sizes[frame.id] = try FrameSize.read(at: url)
                } else {
                    missing.append(frame.id)
                }
            } catch {
                unreadable.append(frame.id)
            }
        }
        let target = anchor.flatMap { sizes[$0] }
        self.anchorID = anchor
        self.size = target
        self.dimensions = sizes
        self.conflicts = recipe.keyframes.compactMap { frame in
            guard let target, let actual = sizes[frame.id], actual != target else { return nil }
            return frame.id
        }
        self.unreadable = unreadable
        self.missing = missing
    }

    public func checkForDrawing() throws {
        if !unreadable.isEmpty {
            throw ProviderError.invalidResponse("Replace unreadable frame(s) before drawing: \(unreadable.joined(separator: ", ")).")
        }
        if let size, !conflicts.isEmpty {
            throw ProviderError.invalidResponse("Fit \(conflicts.joined(separator: ", ")) to \(size) before drawing. Open Export in the app to review.")
        }
    }

    /// Called only after the user confirms the displayed list. No change to an external source photo.
    public func fitConflicts(in workspace: ProjectWorkspace) throws {
        guard let size, !conflicts.isEmpty, unreadable.isEmpty,
              self == FrameCanvas(workspace: workspace, recipe: try workspace.loadRecipe()) else {
            throw ProviderError.invalidResponse("The project changed. Review the canvas again.")
        }
        for id in conflicts {
            try autoreleasepool {
                guard let url = try workspace.checkedFrameURL(for: id) else { throw WorkspaceError.frameNotFound(id) }
                let image = try ImageCodec.loadCGImage(at: url)
                let fitted = try ImageCodec.centerCrop(image, to: size)
                try workspace.saveFrameImage(ImageCodec.encodePNG(fitted), for: id)
            }
        }
    }
}

extension ImageCodec {
    static func displaySize(of source: CGImageSource) -> FrameSize? {
        guard CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? FrameSize(width: h, height: w) : FrameSize(width: w, height: h)
    }

    static func displayImage(from source: CGImageSource) -> CGImage? {
        guard let size = displaySize(of: source),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        if (props[kCGImagePropertyOrientation] as? Int ?? 1) == 1 {
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Scale uniformly to fill the canvas. Crop equal amounts on opposite sides, never stretch.
    public static func centerCrop(_ image: CGImage, to size: FrameSize) throws -> CGImage {
        guard size.width > 0, size.height > 0 else { throw ImagingError.failedToCreateContext(size.width, size.height) }
        if image.width == size.width && image.height == size.height { return image }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: nil, width: size.width, height: size.height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: srgbColorSpace, bitmapInfo: info) else {
            throw ImagingError.failedToCreateContext(size.width, size.height)
        }
        let scale = max(CGFloat(size.width) / CGFloat(image.width), CGFloat(size.height) / CGFloat(image.height))
        let width = CGFloat(image.width) * scale
        let height = CGFloat(image.height) * scale
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (CGFloat(size.width) - width) / 2, y: (CGFloat(size.height) - height) / 2,
                                   width: width, height: height))
        guard let result = ctx.makeImage() else { throw ImagingError.failedToCreateImage }
        return result
    }
}

/// Existing frames set the canvas. The GUI discloses fitting at review. Unattended callers must opt in.
public enum GenerationCanvasPolicy: Sendable {
    case strict, fit

    func prepare(_ image: GeneratedImage, for id: String, workspace: ProjectWorkspace,
                 target: inout FrameSize?) throws -> GeneratedImage {
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png, .jpeg, .heic, .webP].contains(where: { $0.identifier == type }),
              let dimensions = ImageCodec.displaySize(of: source),
              let decoded = ImageCodec.displayImage(from: source),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw ProviderError.invalidResponse("Frame \(id) did not contain a readable image. The previous frame was kept.")
        }
        let original = GeneratedImage(data: image.data, mimeType: UTType(type)?.preferredMIMEType ?? image.mimeType,
                                      textNote: image.textNote)
        guard let expected = target else {
            target = dimensions
            return original
        }
        guard dimensions != expected else { return original }

        // The original paid response remains recoverable even if the user declined automatic fitting.
        try workspace.saveCandidate(original.data, for: id, fileExtension: original.preferredFileExtension)
        guard self == .fit else {
            throw ProviderError.invalidResponse(
                "Frame \(id) returned \(dimensions), expected \(expected). Original saved in history/\(id)/. Import it in the app to fit it without another request."
            )
        }
        let fitted = try ImageCodec.centerCrop(decoded, to: expected)
        return GeneratedImage(data: try ImageCodec.encodePNG(fitted), mimeType: "image/png", textNote: image.textNote)
    }
}
