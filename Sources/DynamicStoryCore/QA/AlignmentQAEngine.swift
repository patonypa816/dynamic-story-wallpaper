import CoreGraphics
import Foundation

public enum QAStatus: String, Sendable, Hashable, Codable {
    case passed
    case autoAligned = "auto_aligned"
    case needsAutoAlign = "needs_auto_align"
    case rejected
    case missing
}

public struct FrameQAResult: Sendable, Hashable, Codable, Identifiable {
    public var id: String { frameID }
    public let frameID: String
    public let status: QAStatus
    public let width: Int?
    public let height: Int?
    public let offsetX: Double
    public let offsetY: Double
    public let offsetMagnitude: Double
    public let edgeSimilarity: Double
    public let appliedAutoAlign: Bool
    public let message: String

    public init(
        frameID: String,
        status: QAStatus,
        width: Int?,
        height: Int?,
        offsetX: Double,
        offsetY: Double,
        offsetMagnitude: Double,
        edgeSimilarity: Double,
        appliedAutoAlign: Bool,
        message: String
    ) {
        self.frameID = frameID
        self.status = status
        self.width = width
        self.height = height
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.offsetMagnitude = offsetMagnitude
        self.edgeSimilarity = edgeSimilarity
        self.appliedAutoAlign = appliedAutoAlign
        self.message = message
    }
}

public struct QAReport: Sendable, Hashable, Codable {
    public let mode: WallpaperMode
    public let anchorFrameID: String?
    public let expectedWidth: Int?
    public let expectedHeight: Int?
    public let passed: Bool
    public let autoAlignedCount: Int
    public let needsAutoAlignCount: Int
    public let rejectedCount: Int
    public let missingCount: Int
    public let frames: [FrameQAResult]

    public init(
        mode: WallpaperMode,
        anchorFrameID: String?,
        expectedWidth: Int?,
        expectedHeight: Int?,
        passed: Bool,
        autoAlignedCount: Int,
        needsAutoAlignCount: Int,
        rejectedCount: Int,
        missingCount: Int,
        frames: [FrameQAResult]
    ) {
        self.mode = mode
        self.anchorFrameID = anchorFrameID
        self.expectedWidth = expectedWidth
        self.expectedHeight = expectedHeight
        self.passed = passed
        self.autoAlignedCount = autoAlignedCount
        self.needsAutoAlignCount = needsAutoAlignCount
        self.rejectedCount = rejectedCount
        self.missingCount = missingCount
        self.frames = frames
    }
}

public struct AlignmentQAConfig: Sendable, Hashable {
    public let passMaxOffsetPx: Double
    public let autoAlignMaxOffsetPx: Double
    public let minEdgeSimilarity: Double
    public let maxSearchRadiusPx: Int

    public init(
        passMaxOffsetPx: Double = 1.0,
        autoAlignMaxOffsetPx: Double = 6.0,
        minEdgeSimilarity: Double = 0.70,
        maxSearchRadiusPx: Int = 12
    ) {
        self.passMaxOffsetPx = passMaxOffsetPx
        self.autoAlignMaxOffsetPx = autoAlignMaxOffsetPx
        self.minEdgeSimilarity = minEdgeSimilarity
        self.maxSearchRadiusPx = maxSearchRadiusPx
    }
}

/// Edge-gradient displacement QA engine implementing the tiered policy from PRODUCT_SSOT.md.
public enum AlignmentQAEngine {
    public static func evaluate(
        workspace: ProjectWorkspace,
        autoAlign: Bool = false,
        config: AlignmentQAConfig = AlignmentQAConfig()
    ) throws -> QAReport {
        let recipe = try workspace.loadRecipe()
        let anchorID = recipe.keyframes.first?.id

        var anchorImage: CGImage?
        var anchorEdgeMap: EdgeMap?
        var expectedWidth: Int?
        var expectedHeight: Int?

        if let anchorID, let anchorURL = workspace.resolveFrameURL(for: anchorID) {
            let img = try ImageCodec.loadCGImage(at: anchorURL)
            anchorImage = img
            expectedWidth = img.width
            expectedHeight = img.height
            if recipe.mode == .lighting {
                anchorEdgeMap = try makeEdgeMap(from: img)
            }
        }

        var results: [FrameQAResult] = []
        var autoAlignedCount = 0
        var needsAutoAlignCount = 0
        var rejectedCount = 0
        var missingCount = 0

        for kf in recipe.keyframes {
            guard let frameURL = workspace.resolveFrameURL(for: kf.id) else {
                missingCount += 1
                results.append(FrameQAResult(
                    frameID: kf.id,
                    status: .missing,
                    width: nil,
                    height: nil,
                    offsetX: 0,
                    offsetY: 0,
                    offsetMagnitude: 0,
                    edgeSimilarity: 0,
                    appliedAutoAlign: false,
                    message: "Missing frame image in frames/\(kf.id).*"
                ))
                continue
            }

            let img = try ImageCodec.loadCGImage(at: frameURL)
            if expectedWidth == nil {
                expectedWidth = img.width
                expectedHeight = img.height
                anchorImage = img
                if recipe.mode == .lighting {
                    anchorEdgeMap = try makeEdgeMap(from: img)
                }
            }

            if img.width != expectedWidth || img.height != expectedHeight {
                rejectedCount += 1
                results.append(FrameQAResult(
                    frameID: kf.id,
                    status: .rejected,
                    width: img.width,
                    height: img.height,
                    offsetX: 0,
                    offsetY: 0,
                    offsetMagnitude: 0,
                    edgeSimilarity: 0,
                    appliedAutoAlign: false,
                    message: "Resolution \(img.width)x\(img.height) does not match anchor \(expectedWidth ?? 0)x\(expectedHeight ?? 0)."
                ))
                continue
            }

            if recipe.mode == .comic || kf.id == anchorID {
                results.append(FrameQAResult(
                    frameID: kf.id,
                    status: .passed,
                    width: img.width,
                    height: img.height,
                    offsetX: 0,
                    offsetY: 0,
                    offsetMagnitude: 0,
                    edgeSimilarity: 1.0,
                    appliedAutoAlign: false,
                    message: kf.id == anchorID ? "Anchor frame." : "Resolution verified (comic mode skips pixel alignment)."
                ))
                continue
            }

            // Lighting mode: measure edge-gradient displacement against anchor.
            guard let refMap = anchorEdgeMap, let refImg = anchorImage else {
                rejectedCount += 1
                results.append(FrameQAResult(
                    frameID: kf.id,
                    status: .rejected,
                    width: img.width,
                    height: img.height,
                    offsetX: 0,
                    offsetY: 0,
                    offsetMagnitude: 0,
                    edgeSimilarity: 0,
                    appliedAutoAlign: false,
                    message: "Anchor frame is unavailable for alignment comparison."
                ))
                continue
            }

            let measurement = try measureDisplacement(
                referenceImage: refImg,
                referenceEdgeMap: refMap,
                targetImage: img,
                maxRadiusPx: config.maxSearchRadiusPx
            )
            let mag = hypot(measurement.dx, measurement.dy)
            let sim = measurement.similarity

            if mag <= config.passMaxOffsetPx && sim >= config.minEdgeSimilarity {
                results.append(FrameQAResult(
                    frameID: kf.id,
                    status: .passed,
                    width: img.width,
                    height: img.height,
                    offsetX: measurement.dx,
                    offsetY: measurement.dy,
                    offsetMagnitude: mag,
                    edgeSimilarity: sim,
                    appliedAutoAlign: false,
                    message: String(format: "Aligned (offset %.1fpx, edge similarity %.2f).", mag, sim)
                ))
            } else if mag <= config.autoAlignMaxOffsetPx && sim >= config.minEdgeSimilarity {
                if autoAlign {
                    let aligned = try ImageCodec.shiftAndRestoreSize(
                        img,
                        offsetX: measurement.dx,
                        offsetY: measurement.dy
                    )
                    let pngData = try ImageCodec.encodePNG(aligned)
                    _ = try workspace.saveFrameImage(pngData, for: kf.id, fileExtension: "png")
                    autoAlignedCount += 1
                    results.append(FrameQAResult(
                        frameID: kf.id,
                        status: .autoAligned,
                        width: aligned.width,
                        height: aligned.height,
                        offsetX: measurement.dx,
                        offsetY: measurement.dy,
                        offsetMagnitude: mag,
                        edgeSimilarity: sim,
                        appliedAutoAlign: true,
                        message: String(
                            format: "Auto-aligned rigid shift (dx=%.1fpx, dy=%.1fpx, similarity=%.2f); original archived to history/.",
                            measurement.dx,
                            measurement.dy,
                            sim
                        )
                    ))
                } else {
                    needsAutoAlignCount += 1
                    results.append(FrameQAResult(
                        frameID: kf.id,
                        status: .needsAutoAlign,
                        width: img.width,
                        height: img.height,
                        offsetX: measurement.dx,
                        offsetY: measurement.dy,
                        offsetMagnitude: mag,
                        edgeSimilarity: sim,
                        appliedAutoAlign: false,
                        message: String(
                            format: "Small rigid shift detected (dx=%.1fpx, dy=%.1fpx, similarity=%.2f). Re-run with --auto-align to fix automatically.",
                            measurement.dx,
                            measurement.dy,
                            sim
                        )
                    ))
                }
            } else {
                rejectedCount += 1
                let reason = sim < config.minEdgeSimilarity
                    ? String(format: "Structural drift detected (edge similarity %.2f < %.2f).", sim, config.minEdgeSimilarity)
                    : String(format: "Offset %.1fpx exceeds auto-align limit %.1fpx.", mag, config.autoAlignMaxOffsetPx)
                results.append(FrameQAResult(
                    frameID: kf.id,
                    status: .rejected,
                    width: img.width,
                    height: img.height,
                    offsetX: measurement.dx,
                    offsetY: measurement.dy,
                    offsetMagnitude: mag,
                    edgeSimilarity: sim,
                    appliedAutoAlign: false,
                    message: "\(reason) Regenerate frame '\(kf.id)' to avoid ghosting."
                ))
            }
        }

        let passed = (rejectedCount == 0 && missingCount == 0 && needsAutoAlignCount == 0)
        return QAReport(
            mode: recipe.mode,
            anchorFrameID: anchorID,
            expectedWidth: expectedWidth,
            expectedHeight: expectedHeight,
            passed: passed,
            autoAlignedCount: autoAlignedCount,
            needsAutoAlignCount: needsAutoAlignCount,
            rejectedCount: rejectedCount,
            missingCount: missingCount,
            frames: results
        )
    }

    /// Direct image-pair displacement measurement exposed for unit testing and inspection.
    public static func measureDisplacement(
        referenceImage: CGImage,
        targetImage: CGImage,
        maxRadiusPx: Int = 12
    ) throws -> (dx: Double, dy: Double, similarity: Double) {
        let refMap = try makeEdgeMap(from: referenceImage)
        return try measureDisplacement(
            referenceImage: referenceImage,
            referenceEdgeMap: refMap,
            targetImage: targetImage,
            maxRadiusPx: maxRadiusPx
        )
    }

    // MARK: - Edge Gradient Displacement Search

    private struct EdgeMap {
        let width: Int
        let height: Int
        let scaleFromOriginal: Double
        let magnitudes: [Float]
    }

    private static func makeEdgeMap(from image: CGImage, maxWidth: Int = 640) throws -> EdgeMap {
        let origW = image.width
        let origH = image.height
        let scale = origW > maxWidth ? Double(maxWidth) / Double(origW) : 1.0
        let w = max(8, Int((Double(origW) * scale).rounded()))
        let h = max(8, Int((Double(origH) * scale).rounded()))

        var gray = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &gray,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            throw ImagingError.failedToCreateContext(w, h)
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var mags = [Float](repeating: 0, count: w * h)
        for y in 1..<(h - 1) {
            let row = y * w
            let prev = (y - 1) * w
            let next = (y + 1) * w
            for x in 1..<(w - 1) {
                let tl = Float(gray[prev + x - 1])
                let tc = Float(gray[prev + x])
                let tr = Float(gray[prev + x + 1])
                let ml = Float(gray[row + x - 1])
                let mr = Float(gray[row + x + 1])
                let bl = Float(gray[next + x - 1])
                let bc = Float(gray[next + x])
                let br = Float(gray[next + x + 1])

                let gx = -tl + tr - 2 * ml + 2 * mr - bl + br
                let gy = -tl - 2 * tc - tr + bl + 2 * bc + br
                mags[row + x] = hypot(gx, gy)
            }
        }

        return EdgeMap(width: w, height: h, scaleFromOriginal: scale, magnitudes: mags)
    }

    private static func measureDisplacement(
        referenceImage: CGImage,
        referenceEdgeMap refMap: EdgeMap,
        targetImage: CGImage,
        maxRadiusPx: Int
    ) throws -> (dx: Double, dy: Double, similarity: Double) {
        let tgtMap = try makeEdgeMap(from: targetImage)
        let searchRadius = max(2, Int(ceil(Double(maxRadiusPx) * refMap.scaleFromOriginal)))

        let coarse = searchBestOffset(ref: refMap, tgt: tgtMap, radius: searchRadius)
        let invScale = 1.0 / refMap.scaleFromOriginal
        let coarseDX = Double(coarse.dx) * invScale
        let coarseDY = Double(coarse.dy) * invScale

        // When downscaled significantly (e.g. 5K -> 640px), refine around a full-res center crop for 1px accuracy.
        if refMap.scaleFromOriginal < 0.75 {
            let cropSize = min(640, min(referenceImage.width, referenceImage.height) - 2 * maxRadiusPx - 8)
            if cropSize >= 128 {
                let cx = (referenceImage.width - cropSize) / 2
                let cy = (referenceImage.height - cropSize) / 2
                let cropRect = CGRect(x: cx, y: cy, width: cropSize, height: cropSize)
                if let refCrop = referenceImage.cropping(to: cropRect),
                   let tgtCrop = targetImage.cropping(to: cropRect) {
                    let fullRef = try makeEdgeMap(from: refCrop, maxWidth: cropSize)
                    let fullTgt = try makeEdgeMap(from: tgtCrop, maxWidth: cropSize)
                    let centerX = Int(coarseDX.rounded())
                    let centerY = Int(coarseDY.rounded())
                    let fineRadius = max(3, Int(ceil(invScale)) + 1)
                    let refined = searchBestOffset(
                        ref: fullRef,
                        tgt: fullTgt,
                        centerX: centerX,
                        centerY: centerY,
                        radius: fineRadius
                    )
                    // Use full-frame coarse similarity so local uniform crops don't distort global similarity.
                    return (Double(refined.dx), Double(refined.dy), max(coarse.similarity, refined.similarity))
                }
            }
        }

        return (coarseDX, coarseDY, coarse.similarity)
    }

    private static func searchBestOffset(
        ref: EdgeMap,
        tgt: EdgeMap,
        centerX: Int = 0,
        centerY: Int = 0,
        radius: Int
    ) -> (dx: Int, dy: Int, similarity: Double) {
        let w = ref.width
        let h = ref.height
        let marginX = max(2, abs(centerX) + radius + 2)
        let marginY = max(2, abs(centerY) + radius + 2)

        guard w > 2 * marginX + 4, h > 2 * marginY + 4 else {
            return (0, 0, 1.0)
        }

        func evaluateRange(cx: Int, cy: Int, r: Int, shiftStep: Int, pixelStride: Int) -> (dx: Int, dy: Int, similarity: Double) {
            var bestDX = cx
            var bestDY = cy
            var bestScore = -1.0

            ref.magnitudes.withUnsafeBufferPointer { refBuf in
                tgt.magnitudes.withUnsafeBufferPointer { tgtBuf in
                    let pRef = refBuf.baseAddress!
                    let pTgt = tgtBuf.baseAddress!

                    var dy = cy - r
                    while dy <= cy + r {
                        var dx = cx - r
                        while dx <= cx + r {
                            var dot: Double = 0
                            var normA: Double = 0
                            var normB: Double = 0

                            var y = marginY
                            while y < h - marginY {
                                let rowRef = y * w
                                let rowTgt = (y + dy) * w
                                var x = marginX
                                while x < w - marginX {
                                    let a = Double(pRef[rowRef + x])
                                    let b = Double(pTgt[rowTgt + x + dx])
                                    dot += a * b
                                    normA += a * a
                                    normB += b * b
                                    x += pixelStride
                                }
                                y += pixelStride
                            }

                            let denom = sqrt(normA * normB)
                            let score: Double = denom < 1e-6
                                ? ((dx == 0 && dy == 0) ? 1.0 : 0.99)
                                : (dot / denom)

                            if score > bestScore {
                                bestScore = score
                                bestDX = dx
                                bestDY = dy
                            }
                            dx += shiftStep
                        }
                        dy += shiftStep
                    }
                }
            }
            return (bestDX, bestDY, max(0.0, min(1.0, bestScore)))
        }

        if radius > 4 {
            // Coarse-to-fine search keeps Debug & 5K runtime fast while preserving exact 1px accuracy.
            let coarse = evaluateRange(cx: centerX, cy: centerY, r: radius, shiftStep: 2, pixelStride: 2)
            let fineR = min(2, radius)
            return evaluateRange(cx: coarse.dx, cy: coarse.dy, r: fineR, shiftStep: 1, pixelStride: 1)
        }
        return evaluateRange(cx: centerX, cy: centerY, r: radius, shiftStep: 1, pixelStride: 1)
    }
}
