import CoreGraphics
import Darwin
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
    case verificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRecipe(let issues):
            let summary = issues.filter { $0.severity == .error }.map(\.message).joined(separator: "; ")
            return "Recipe validation failed: \(summary)"
        case .qaFailed(let report):
            let problems = report.frames.filter { [.rejected, .missing, .needsAutoAlign].contains($0.status) }
                .map { "\($0.frameID) · \($0.message)" }.joined(separator: " ")
            return "QA check failed (\(report.rejectedCount) rejected, \(report.missingCount) missing, \(report.needsAutoAlignCount) need auto-align). \(problems)"
        case .destinationCreationFailed(let url):
            return "Failed to create HEIC destination at \(url.path)."
        case .metadataCreationFailed(let detail):
            return "Failed to build dynamic wallpaper metadata: \(detail)"
        case .finalizeFailed(let url):
            return "Failed to finalize HEIC file at \(url.path)."
        case .inspectionFailed(let url):
            return "Failed to inspect HEIC file at \(url.path)."
        case .verificationFailed(let detail):
            return "HEIC verification failed: \(detail)"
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

        // A static HEIC may have neither tag. A present but broken tag must never be
        // repaired with guessed cover indices or silently shortened schedule entries.
        if let metadata = CGImageSourceCopyMetadataAtIndex(src, 0, nil) {
            func payload(_ name: String) throws -> ([String: Any], Int, Int)? {
                guard let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:\(name)" as CFString)
                else { return nil }
                guard let value = CGImageMetadataTagCopyValue(tag) as? String,
                      let data = Data(base64Encoded: value),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let ap = plist["ap"] as? [String: Any],
                      let light = ap["l"] as? Int, (0..<count).contains(light),
                      let dark = ap["d"] as? Int, (0..<count).contains(dark)
                else { throw HEICError.verificationFailed("Invalid \(name) metadata or cover indices.") }
                return (plist, light, dark)
            }

            if let (plist, light, dark) = try payload("h24") {
                guard let items = plist["ti"] as? [[String: Any]], !items.isEmpty else {
                    throw HEICError.verificationFailed("Missing h24 schedule.")
                }
                var entries: [H24TimeEntry] = []
                for item in items {
                    guard let idx = item["i"] as? Int, (0..<count).contains(idx),
                          let time = item["t"] as? Double, (0..<1).contains(time),
                          time >= (entries.last?.timeFraction ?? 0)
                    else { throw HEICError.verificationFailed("Invalid h24 entry at index \(entries.count).") }
                    entries.append(H24TimeEntry(frameIndex: idx, timeFraction: time))
                }
                h24Info = H24MetadataInfo(lightFrameIndex: light, darkFrameIndex: dark, timeEntries: entries)
            }
            if let (plist, light, dark) = try payload("solar") {
                guard let items = plist["si"] as? [[String: Any]], !items.isEmpty else {
                    throw HEICError.verificationFailed("Missing solar schedule.")
                }
                let entries = try items.map { item -> SolarEntry in
                    guard let idx = item["i"] as? Int, (0..<count).contains(idx),
                          let altitude = item["a"] as? Double, altitude.isFinite,
                          let azimuth = item["z"] as? Double, azimuth.isFinite
                    else { throw HEICError.verificationFailed("Invalid solar entry.") }
                    return SolarEntry(frameIndex: idx, altitude: altitude, azimuth: azimuth)
                }
                solarInfo = SolarMetadataInfo(lightFrameIndex: light, darkFrameIndex: dark, solarEntries: entries)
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

        let destinationURL = outputURL ?? workspace.defaultOutputHEICURL(for: recipe)
        guard destinationURL.pathExtension.lowercased() == "heic" else {
            throw HEICError.verificationFailed("The destination must have a .heic extension.")
        }
        try workspace.checkArtworkOutput(destinationURL, recipe: recipe)
        // Interpolation is safe only after alignment has passed, including CLI exports.
        if recipe.mode == .lighting || !skipQA {
            let qaReport = try AlignmentQAEngine.evaluate(workspace: workspace, autoAlign: autoAlign)
            guard qaReport.passed else {
                throw HEICError.qaFailed(qaReport)
            }
        }

        let plan = try TimelinePlanner.plan(for: recipe)
        try workspace.ensureDirectoriesExist()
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

        guard let source = cgImages[plan.frames[0].fromFrameID] else {
            throw WorkspaceError.frameNotFound(plan.frames[0].fromFrameID)
        }
        // Even a comic export with --skip-qa must never mix image sizes.
        for (id, image) in cgImages where image.width != source.width || image.height != source.height {
            throw HEICError.verificationFailed(
                "Frame \(id) is \(image.width) × \(image.height). Expected \(source.width) × \(source.height)."
            )
        }
        // Stage on the same volume, so the final rename is atomic even when replacing a file.
        let stagingURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".dsw-\(UUID().uuidString).heic")
        defer { try? FileManager.default.removeItem(at: stagingURL) }
        guard let dest = CGImageDestinationCreateWithURL(
            stagingURL as CFURL,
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

        let inspection = try verifyAndCommit(
            staged: stagingURL, to: destinationURL, plan: plan, width: source.width, height: source.height
        )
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

    static func verifyAndCommit(
        staged: URL, to destination: URL, plan: TimelinePlan, width: Int, height: Int
    ) throws -> HEICInspectionReport {
        let actual = try HEICInspector.inspect(url: staged)
        guard actual.frameCount == plan.frames.count, actual.fileSizeBytes > 0,
              actual.width == width, actual.height == height else {
            throw HEICError.verificationFailed("Image count or dimensions differ from the render plan.")
        }
        switch plan.driver {
        case .time:
            let expected = H24MetadataInfo(
                lightFrameIndex: plan.lightAppearanceFrameIndex, darkFrameIndex: plan.darkAppearanceFrameIndex,
                timeEntries: plan.timeEntries
            )
            guard actual.h24 == expected, actual.solar == nil else {
                throw HEICError.verificationFailed("Clock schedule or covers differ from the render plan.")
            }
        case .solar:
            let expected = SolarMetadataInfo(
                lightFrameIndex: plan.lightAppearanceFrameIndex, darkFrameIndex: plan.darkAppearanceFrameIndex,
                solarEntries: plan.solarEntries
            )
            guard actual.solar == expected, actual.h24 == nil else {
                throw HEICError.verificationFailed("Solar schedule or covers differ from the render plan.")
            }
        }

        guard rename(staged.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return HEICInspectionReport(
            filePath: destination.path, fileSizeBytes: actual.fileSizeBytes, frameCount: actual.frameCount,
            width: actual.width, height: actual.height, h24: actual.h24, solar: actual.solar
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
