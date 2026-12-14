import Accelerate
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
        let anchorID = workspace.resolveAnchorFrameID(for: recipe)

        var anchorEdgeMap: EdgeMap?
        var expectedWidth: Int?
        var expectedHeight: Int?

        if let anchorID, let anchorURL = workspace.resolveFrameURL(for: anchorID) {
            let img = try ImageCodec.loadCGImage(at: anchorURL)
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
            if img.width != expectedWidth || img.height != expectedHeight {
                rejectedCount += 1
                let message: String
                if let expectedWidth, let expectedHeight {
                    message = "Resolution \(img.width)x\(img.height) does not match anchor \(expectedWidth)x\(expectedHeight)."
                } else {
                    message = "Anchor frame is unavailable for comparison."
                }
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
                    message: message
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
            guard let refMap = anchorEdgeMap else {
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

        let passed = anchorID != nil && rejectedCount == 0 && missingCount == 0 && needsAutoAlignCount == 0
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
            referenceEdgeMap: refMap,
            targetImage: targetImage,
            maxRadiusPx: maxRadiusPx
        )
    }

    // MARK: - Edge Gradient Displacement Search

    private struct EdgeMap {
        let width: Int
        let height: Int
        let magnitudes: [Float]
    }

    private struct Offset {
        let x: Int
        let y: Int

        static let zero = Offset(x: 0, y: 0)

        var squaredLength: Int { x * x + y * y }
    }

    private static func makeEdgeMap(from image: CGImage) throws -> EdgeMap {
        let width = image.width
        let height = image.height
        var gray = [UInt8](repeating: 0, count: width * height)
        try gray.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                throw ImagingError.failedToCreateContext(width, height)
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        // Keep the Sobel calculation at native resolution. Reuse scratch rows so a 5K frame
        // does not require allocating a full-size image for each gradient direction.
        let bandHeight = min(128, height)
        let pixelCount = width * height
        let rowBytes = width * MemoryLayout<Float>.stride
        let luminance = UnsafeMutablePointer<Float>.allocate(capacity: pixelCount)
        let gradientX = UnsafeMutablePointer<Float>.allocate(capacity: width * bandHeight)
        let gradientY = UnsafeMutablePointer<Float>.allocate(capacity: width * bandHeight)
        defer {
            luminance.deallocate()
            gradientX.deallocate()
            gradientY.deallocate()
        }
        gray.withUnsafeBufferPointer {
            vDSP_vfltu8($0.baseAddress!, 1, luminance, 1, vDSP_Length(pixelCount))
        }
        var source = vImage_Buffer(
            data: luminance,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: rowBytes
        )
        let kernelX: [Float] = [-1, 0, 1, -2, 0, 2, -1, 0, 1]
        let kernelY: [Float] = [-1, -2, -1, 0, 0, 0, 1, 2, 1]
        let flags = vImage_Flags(kvImageEdgeExtend)
        var magnitudes = [Float](repeating: 0, count: pixelCount)
        try magnitudes.withUnsafeMutableBufferPointer { result in
            for y in stride(from: 0, to: height, by: bandHeight) {
                let rows = min(bandHeight, height - y)
                var xBand = vImage_Buffer(
                    data: gradientX,
                    height: vImagePixelCount(rows),
                    width: vImagePixelCount(width),
                    rowBytes: rowBytes
                )
                var yBand = xBand
                yBand.data = UnsafeMutableRawPointer(gradientY)
                let startRow = vImagePixelCount(y)
                guard
                    vImageConvolve_PlanarF(&source, &xBand, nil, 0, startRow, kernelX, 3, 3, 0, flags) == kvImageNoError,
                    vImageConvolve_PlanarF(&source, &yBand, nil, 0, startRow, kernelY, 3, 3, 0, flags) == kvImageNoError
                else {
                    throw ImagingError.failedToCreateImage
                }
                vDSP_vdist(gradientX, 1, gradientY, 1, result.baseAddress! + y * width, 1, vDSP_Length(width * rows))
            }
        }
        return EdgeMap(width: width, height: height, magnitudes: magnitudes)
    }

    private static func measureDisplacement(
        referenceEdgeMap ref: EdgeMap,
        targetImage: CGImage,
        maxRadiusPx: Int
    ) throws -> (dx: Double, dy: Double, similarity: Double) {
        let width = ref.width
        let height = ref.height
        guard width == targetImage.width, height == targetImage.height else { return (0, 0, 0) }

        let target = try makeEdgeMap(from: targetImage)
        let radius = max(0, min(maxRadiusPx, (min(width, height) - 3) / 2))
        let margin = radius + 1
        guard width > 2 * margin, height > 2 * margin else {
            return (0, 0, ref.magnitudes == target.magnitudes ? 1 : 0)
        }

        let best = ref.magnitudes.withUnsafeBufferPointer { refBuffer in
            target.magnitudes.withUnsafeBufferPointer { targetBuffer in
                let a = refBuffer.baseAddress!
                let b = targetBuffer.baseAddress!
                let refSamples = strongestEdges(in: a, width: width, height: height, margin: margin)
                let targetSamples = strongestEdges(in: b, width: width, height: height, margin: margin)

                var hypotheses: [(offset: Offset, score: Double)] = []
                for dy in -radius...radius {
                    for dx in -radius...radius {
                        let shift = dy * width + dx
                        var agreement = EdgeAgreement()
                        for i in refSamples {
                            agreement.add(Double(a[i]), Double(b[i + shift]))
                        }
                        for i in targetSamples {
                            agreement.add(Double(a[i - shift]), Double(b[i]))
                        }
                        hypotheses.append((Offset(x: dx, y: dy), agreement.score))
                    }
                }
                hypotheses.sort { lhs, rhs in
                    if lhs.score == rhs.score {
                        return lhs.offset.squaredLength < rhs.offset.squaredLength
                    }
                    return lhs.score > rhs.score
                }

                // Sparse evidence proposes integer shifts. Only whole-frame correlation sets the
                // final similarity, so even a perfect local match cannot hide other changed areas.
                func scoreWholeFrame(_ offset: Offset) -> Double {
                    let start = margin * width + margin
                    let shift = offset.y * width + offset.x
                    let rowLength = vDSP_Length(width - 2 * margin)
                    var agreement = EdgeAgreement()
                    for row in 0..<(height - 2 * margin) {
                        let index = start + row * width
                        let refRow = a + index
                        let targetRow = b + index + shift
                        var dot: Float = 0
                        var leftEnergy: Float = 0
                        var rightEnergy: Float = 0
                        vDSP_dotpr(refRow, 1, targetRow, 1, &dot, rowLength)
                        vDSP_svesq(refRow, 1, &leftEnergy, rowLength)
                        vDSP_svesq(targetRow, 1, &rightEnergy, rowLength)
                        agreement.dot += Double(dot)
                        agreement.leftEnergy += Double(leftEnergy)
                        agreement.rightEnergy += Double(rightEnergy)
                    }
                    return agreement.score
                }

                var bestOffset = Offset.zero
                var bestScore = scoreWholeFrame(bestOffset)
                for (offset, _) in hypotheses.prefix(3) where offset.squaredLength != 0 {
                    let score = scoreWholeFrame(offset)
                    if score > bestScore + 1e-6
                        || (abs(score - bestScore) <= 1e-6 && offset.squaredLength < bestOffset.squaredLength) {
                        bestOffset = offset
                        bestScore = score
                    }
                }
                return (bestOffset, bestScore)
            }
        }
        return (Double(best.0.x), Double(best.0.y), best.1)
    }

    /// Native pixel coordinates of an edge in each textured tile, spread across the frame.
    /// Sampling both images gives added and removed structure equal opportunity to affect search.
    private static func strongestEdges(
        in edges: UnsafePointer<Float>,
        width: Int,
        height: Int,
        margin: Int
    ) -> [Int] {
        let tileSize = max(8, max(width, height) / 64)
        var positions: [Int] = []
        for y in stride(from: margin, to: height - margin, by: tileSize) {
            for x in stride(from: margin, to: width - margin, by: tileSize) {
                let columns = vDSP_Length(min(tileSize, width - margin - x))
                var peak: Float = 0
                var position = 0
                for row in y..<min(y + tileSize, height - margin) {
                    let start = row * width + x
                    var rowPeak: Float = 0
                    var rowPosition: vDSP_Length = 0
                    vDSP_maxvi(edges + start, 1, &rowPeak, &rowPosition, columns)
                    if rowPeak > peak {
                        peak = rowPeak
                        position = start + Int(rowPosition)
                    }
                }
                if peak > 0 {
                    positions.append(position)
                }
            }
        }
        return positions
    }

    private struct EdgeAgreement {
        var dot = 0.0
        var leftEnergy = 0.0
        var rightEnergy = 0.0

        mutating func add(_ left: Double, _ right: Double) {
            dot += left * right
            leftEnergy += left * left
            rightEnergy += right * right
        }

        var score: Double {
            if leftEnergy == 0 || rightEnergy == 0 {
                return leftEnergy == rightEnergy ? 1 : 0
            }
            return min(1, dot / sqrt(leftEnergy * rightEnergy))
        }
    }
}
