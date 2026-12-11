import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct H24MetadataInfo: Sendable, Hashable, Codable {
    public let lightFrameIndex: Int
    public let darkFrameIndex: Int
    public let timeEntries: [H24TimeEntry]

    public init(lightFrameIndex: Int, darkFrameIndex: Int, timeEntries: [H24TimeEntry]) {
        self.lightFrameIndex = lightFrameIndex
        self.darkFrameIndex = darkFrameIndex
        self.timeEntries = timeEntries
    }
}

public struct SolarMetadataInfo: Sendable, Hashable, Codable {
    public let lightFrameIndex: Int
    public let darkFrameIndex: Int
    public let solarEntries: [SolarEntry]

    public init(lightFrameIndex: Int, darkFrameIndex: Int, solarEntries: [SolarEntry]) {
        self.lightFrameIndex = lightFrameIndex
        self.darkFrameIndex = darkFrameIndex
        self.solarEntries = solarEntries
    }
}

public struct HEICInspectionReport: Sendable, Hashable, Codable {
    public let filePath: String
    public let fileSizeBytes: Int64
    public let frameCount: Int
    public let width: Int
    public let height: Int
    public let h24: H24MetadataInfo?
    public let solar: SolarMetadataInfo?

    public init(
        filePath: String,
        fileSizeBytes: Int64,
        frameCount: Int,
        width: Int,
        height: Int,
        h24: H24MetadataInfo?,
        solar: SolarMetadataInfo? = nil
    ) {
        self.filePath = filePath
        self.fileSizeBytes = fileSizeBytes
        self.frameCount = frameCount
        self.width = width
        self.height = height
        self.h24 = h24
        self.solar = solar
    }
}

public struct PackResult: Sendable, Hashable, Codable {
    public let outputPath: String
    public let fileSizeBytes: Int64
    public let frameCount: Int
    public let width: Int
    public let height: Int
    public let mode: WallpaperMode
    public let inspection: HEICInspectionReport

    public init(
        outputPath: String,
        fileSizeBytes: Int64,
        frameCount: Int,
        width: Int,
        height: Int,
        mode: WallpaperMode,
        inspection: HEICInspectionReport
    ) {
        self.outputPath = outputPath
        self.fileSizeBytes = fileSizeBytes
        self.frameCount = frameCount
        self.width = width
        self.height = height
        self.mode = mode
        self.inspection = inspection
    }
}

public enum HEICError: Error, LocalizedError, Sendable {
    case invalidRecipe([ValidationIssue])
    case qaFailed(QAReport)
    case destinationCreationFailed(URL)
    case metadataCreationFailed(String)
    case finalizeFailed(URL)
    case inspectionFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidRecipe(let issues):
            let summary = issues.filter { $0.severity == .error }.map(\.message).joined(separator: "; ")
            return "Recipe validation failed: \(summary)"
        case .qaFailed(let report):
            return "QA check failed (\(report.rejectedCount) rejected, \(report.missingCount) missing, \(report.needsAutoAlignCount) need auto-align)."
        case .destinationCreationFailed(let url):
            return "Failed to create HEIC destination at \(url.path)."
        case .metadataCreationFailed(let detail):
            return "Failed to build apple_desktop:h24 metadata: \(detail)"
        case .finalizeFailed(let url):
            return "Failed to finalize HEIC file at \(url.path)."
        case .inspectionFailed(let url):
            return "Failed to inspect HEIC file at \(url.path)."
        }
    }
}

public enum HEICInspector {
    public static func inspect(url: URL) throws -> HEICInspectionReport {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw HEICError.inspectionFailed(url)
        }
        let count = CGImageSourceGetCount(src)
        guard count > 0, let firstImg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw HEICError.inspectionFailed(url)
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        var h24Info: H24MetadataInfo?
        var solarInfo: SolarMetadataInfo?

        if let metadata = CGImageSourceCopyMetadataAtIndex(src, 0, nil) {
            if let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:h24" as CFString),
               let base64Str = CGImageMetadataTagCopyValue(tag) as? String,
               let plistData = Data(base64Encoded: base64Str),
               let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] {
                let ap = plist["ap"] as? [String: Any]
                let lightIdx = (ap?["l"] as? Int) ?? 0
                let darkIdx = (ap?["d"] as? Int) ?? max(0, count - 1)
                let tiRaw = plist["ti"] as? [[String: Any]] ?? []
                let entries: [H24TimeEntry] = tiRaw.compactMap { dict in
                    guard let idx = dict["i"] as? Int, let t = dict["t"] as? Double else { return nil }
                    return H24TimeEntry(frameIndex: idx, timeFraction: t)
                }
                h24Info = H24MetadataInfo(lightFrameIndex: lightIdx, darkFrameIndex: darkIdx, timeEntries: entries)
            }

            if let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:solar" as CFString),
               let base64Str = CGImageMetadataTagCopyValue(tag) as? String,
               let plistData = Data(base64Encoded: base64Str),
               let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] {
                let ap = plist["ap"] as? [String: Any]
                let lightIdx = (ap?["l"] as? Int) ?? 0
                let darkIdx = (ap?["d"] as? Int) ?? max(0, count - 1)
                let siRaw = plist["si"] as? [[String: Any]] ?? []
                let entries: [SolarEntry] = siRaw.compactMap { dict in
                    guard let idx = dict["i"] as? Int,
                          let a = dict["a"] as? Double,
                          let z = dict["z"] as? Double else { return nil }
                    return SolarEntry(frameIndex: idx, altitude: a, azimuth: z)
                }
                solarInfo = SolarMetadataInfo(lightFrameIndex: lightIdx, darkFrameIndex: darkIdx, solarEntries: entries)
            }
        }

        return HEICInspectionReport(
            filePath: url.path,
            fileSizeBytes: fileSize,
            frameCount: count,
            width: firstImg.width,
            height: firstImg.height,
            h24: h24Info,
            solar: solarInfo
        )
    }
}

public enum HEICPacker {
    public static func pack(
        workspace: ProjectWorkspace,
        outputURL: URL? = nil,
        compressionQuality: Double = 0.88,
        autoAlign: Bool = false,
        skipQA: Bool = false,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) throws -> PackResult {
        let recipe = try workspace.loadRecipe()
        let validation = RecipeValidator.validate(recipe, workspace: workspace)
        guard validation.isValid else {
            throw HEICError.invalidRecipe(validation.issues)
        }

        if !skipQA {
            let qaReport = try AlignmentQAEngine.evaluate(workspace: workspace, autoAlign: autoAlign)
            guard qaReport.passed else {
                throw HEICError.qaFailed(qaReport)
            }
        }

        let plan = try TimelinePlanner.plan(for: recipe)
        try workspace.ensureDirectoriesExist()
        let destinationURL = outputURL ?? workspace.defaultOutputHEICURL(for: recipe)
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        // Preload source images (and pixel buffers only when lighting interpolation is needed).
        var cgImages: [String: CGImage] = [:]
        var pixelBuffers: [String: PixelBuffer] = [:]
        for kf in recipe.keyframes {
            guard let url = workspace.resolveFrameURL(for: kf.id) else {
                throw WorkspaceError.frameNotFound(kf.id)
            }
            if recipe.mode == .lighting {
                let (cg, buf) = try ImageCodec.loadPixelBuffer(at: url)
                cgImages[kf.id] = cg
                pixelBuffers[kf.id] = buf
            } else {
                cgImages[kf.id] = try ImageCodec.loadCGImage(at: url)
            }
        }

        guard let dest = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.heic.identifier as CFString,
            plan.frames.count,
            nil
        ) else {
            throw HEICError.destinationCreationFailed(destinationURL)
        }

        let metadata = try buildDesktopMetadata(plan: plan)
        let options: CFDictionary = [
            kCGImageDestinationLossyCompressionQuality: max(0.1, min(1.0, compressionQuality)),
        ] as CFDictionary

        for (idx, frameSpec) in plan.frames.enumerated() {
            try autoreleasepool {
                let frameImage: CGImage
                if recipe.mode == .comic || frameSpec.fromFrameID == frameSpec.toFrameID || frameSpec.weight <= 0.0001 {
                    guard let src = cgImages[frameSpec.fromFrameID] else {
                        throw WorkspaceError.frameNotFound(frameSpec.fromFrameID)
                    }
                    frameImage = src
                } else if frameSpec.weight >= 0.9999 {
                    guard let src = cgImages[frameSpec.toFrameID] else {
                        throw WorkspaceError.frameNotFound(frameSpec.toFrameID)
                    }
                    frameImage = src
                } else {
                    guard let a = pixelBuffers[frameSpec.fromFrameID],
                          let b = pixelBuffers[frameSpec.toFrameID] else {
                        throw WorkspaceError.frameNotFound(frameSpec.fromFrameID)
                    }
                    frameImage = try LinearRGBBlender.blend(a, b, weight: frameSpec.weight)
                }

                if idx == 0 {
                    CGImageDestinationAddImageAndMetadata(dest, frameImage, metadata, options)
                } else {
                    CGImageDestinationAddImage(dest, frameImage, options)
                }
                onProgress?(idx + 1, plan.frames.count, frameSpec.label)
            }
        }

        guard CGImageDestinationFinalize(dest) else {
            throw HEICError.finalizeFailed(destinationURL)
        }

        let inspection = try HEICInspector.inspect(url: destinationURL)
        return PackResult(
            outputPath: destinationURL.path,
            fileSizeBytes: inspection.fileSizeBytes,
            frameCount: inspection.frameCount,
            width: inspection.width,
            height: inspection.height,
            mode: recipe.mode,
            inspection: inspection
        )
    }

    private static func buildDesktopMetadata(plan: TimelinePlan) throws -> CGImageMetadata {
        let tagName: String
        let plistDict: [String: Any]

        switch plan.driver {
        case .time:
            tagName = "h24"
            let tiArray: [[String: Any]] = plan.timeEntries.map { entry in
                ["i": entry.frameIndex, "t": entry.timeFraction]
            }
            plistDict = [
                "ap": [
                    "l": plan.lightAppearanceFrameIndex,
                    "d": plan.darkAppearanceFrameIndex,
                ],
                "ti": tiArray,
            ]

        case .solar:
            tagName = "solar"
            let siArray: [[String: Any]] = plan.solarEntries.map { entry in
                ["i": entry.frameIndex, "a": entry.altitude, "z": entry.azimuth]
            }
            plistDict = [
                "ap": [
                    "l": plan.lightAppearanceFrameIndex,
                    "d": plan.darkAppearanceFrameIndex,
                ],
                "si": siArray,
            ]
        }

        let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .binary, options: 0)
        let base64Str = plistData.base64EncodedString()

        let metadata = CGImageMetadataCreateMutable()
        let ns = "http://ns.apple.com/namespace/1.0/" as CFString
        let prefix = "apple_desktop" as CFString
        var err: Unmanaged<CFError>?
        guard CGImageMetadataRegisterNamespaceForPrefix(metadata, ns, prefix, &err) else {
            throw HEICError.metadataCreationFailed("Namespace registration failed: \(String(describing: err?.takeRetainedValue()))")
        }
        guard let tag = CGImageMetadataTagCreate(ns, prefix, tagName as CFString, .string, base64Str as CFString) else {
            throw HEICError.metadataCreationFailed("Tag creation failed for \(tagName)")
        }
        guard CGImageMetadataSetTagWithPath(metadata, nil, "apple_desktop:\(tagName)" as CFString, tag) else {
            throw HEICError.metadataCreationFailed("Setting tag path failed for \(tagName)")
        }
        return metadata
    }
}
