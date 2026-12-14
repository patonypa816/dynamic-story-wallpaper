import CoreGraphics
import Foundation
import Testing
@testable import DynamicStoryCore

private enum HighResolutionScene {
    case flat
    case matchingCenter
    case alteredOutsideCenter
    case uniform
}

private func makeHighResolutionScene(
    width: Int,
    height: Int,
    shiftX: Int = 0,
    shiftY: Int = 0,
    brightness: CGFloat = 1,
    scene: HighResolutionScene = .flat
) throws -> CGImage {
    let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    let context = try #require(CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: ImageCodec.srgbColorSpace,
        bitmapInfo: bitmapInfo
    ))
    context.setFillColor(gray: 0.12 * brightness, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.translateBy(x: CGFloat(shiftX), y: -CGFloat(shiftY))
    if scene == .matchingCenter || scene == .alteredOutsideCenter {
        context.setFillColor(gray: 0.80 * brightness, alpha: 1)
        context.fill(CGRect(x: width / 2 - 122, y: height / 2 - 22, width: 244, height: 44))
        context.fill(CGRect(x: width / 2 - 22, y: height / 2 - 122, width: 44, height: 244))
    }

    if scene == .alteredOutsideCenter {
        context.setFillColor(gray: 0.91 * brightness, alpha: 1)
        context.fillEllipse(in: CGRect(x: width / 5, y: height / 6, width: width / 4, height: height / 2))
        context.fill(CGRect(x: 2 * width / 3, y: 2 * height / 3, width: width / 4, height: height / 8))
        context.fill(CGRect(x: width / 2, y: height / 8, width: width / 3, height: height / 24))
    } else if scene != .uniform {
        context.setFillColor(gray: 0.91 * brightness, alpha: 1)
        context.fill(CGRect(x: 101, y: height / 5, width: width / 8, height: height / 2))
        context.fill(CGRect(x: 2 * width / 3, y: 5 * height / 6, width: width / 4, height: height / 9))
        context.fillEllipse(in: CGRect(x: 4 * width / 5, y: height / 4, width: width / 11, height: height / 3))
        context.setFillColor(gray: 0.64 * brightness, alpha: 1)
        context.fillEllipse(in: CGRect(x: width / 4, y: height / 9, width: width / 7, height: height / 5))
        context.fill(CGRect(x: width / 3, y: 7 * height / 8, width: width / 10, height: height / 13))
    }
    return try #require(context.makeImage())
}

@Suite(.serialized)
struct HighResolutionAlignmentTests {
    @Test("Four identical 4K PNG frames pass with a flat center")
    func identicalFourKFrames() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = try ProjectWorkspace.initialize(at: directory, title: "4K alignment", mode: .lighting)
        let recipe = try workspace.loadRecipe()
        let png = try ImageCodec.encodePNG(makeHighResolutionScene(width: 3840, height: 2160))
        _ = try workspace.saveFrameImage(png, for: recipe.keyframes[1].id)
        for frame in recipe.keyframes {
            if frame.id == recipe.keyframes[1].id { continue }
            _ = try workspace.saveFrameImage(png, for: frame.id)
        }

        let report = try AlignmentQAEngine.evaluate(workspace: workspace)

        #expect(report.passed)
        #expect(report.anchorFrameID == recipe.keyframes[1].id)
        #expect(report.frames.map(\.frameID) == recipe.keyframes.map(\.id))
        #expect(report.frames.allSatisfy { $0.status == .passed && $0.offsetMagnitude == 0 })
    }

    @Test("5K QA measures odd shifts, fixes a six-pixel shift, and rejects a seven-pixel shift")
    func fiveKTieredPolicy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = try ProjectWorkspace.initialize(at: directory, title: "5K alignment", mode: .lighting)
        let recipe = try workspace.loadRecipe()
        let width = 5120
        let height = 2880
        let frames: [(x: Int, y: Int, brightness: CGFloat)] = [(0, 0, 1), (3, -2, 0.58), (0, 6, 0.7), (-7, 0, 0.8)]
        for (frame, variant) in zip(recipe.keyframes, frames) {
            let png = try ImageCodec.encodePNG(makeHighResolutionScene(
                width: width, height: height, shiftX: variant.x, shiftY: variant.y, brightness: variant.brightness
            ))
            _ = try workspace.saveFrameImage(png, for: frame.id)
        }

        let fixed = try AlignmentQAEngine.evaluate(workspace: workspace, autoAlign: true)
        #expect(fixed.frames[1].status == .autoAligned)
        #expect(fixed.frames[1].offsetX == 3 && fixed.frames[1].offsetY == -2)
        #expect(fixed.frames[2].status == .autoAligned)
        #expect(fixed.frames[2].offsetX == 0 && fixed.frames[2].offsetY == 6)
        #expect(fixed.frames[3].status == .rejected)
        #expect(fixed.frames[3].offsetX == -7 && fixed.frames[3].offsetY == 0)
        #expect(fixed.frames[3].edgeSimilarity >= AlignmentQAConfig().minEdgeSimilarity)
        #expect(try workspace.listHistory(for: recipe.keyframes[1].id).count == 1)
        #expect(try workspace.listHistory(for: recipe.keyframes[2].id).count == 1)
        #expect(try workspace.listHistory(for: recipe.keyframes[3].id).isEmpty)

        let rechecked = try AlignmentQAEngine.evaluate(workspace: workspace)
        #expect(rechecked.frames[1].status == .passed)
        #expect(rechecked.frames[2].status == .passed)
        #expect(rechecked.frames[3].status == .rejected)
    }

    @Test("4K edge scoring accounts for both the center and surroundings")
    func structureAcrossFourKFrame() throws {
        let width = 3840
        let height = 2160
        let anchor = try makeHighResolutionScene(width: width, height: height, scene: .matchingCenter)
        let relit = try makeHighResolutionScene(width: width, height: height, brightness: 0.38, scene: .matchingCenter)
        let drift = try makeHighResolutionScene(width: width, height: height, scene: .alteredOutsideCenter)
        let uniform = try makeHighResolutionScene(width: width, height: height, scene: .uniform)

        let relitResult = try AlignmentQAEngine.measureDisplacement(referenceImage: anchor, targetImage: relit)
        #expect(relitResult.dx == 0 && relitResult.dy == 0)
        #expect(relitResult.similarity >= AlignmentQAConfig().minEdgeSimilarity)
        let driftResult = try AlignmentQAEngine.measureDisplacement(referenceImage: anchor, targetImage: drift)
        #expect(driftResult.similarity < AlignmentQAConfig().minEdgeSimilarity)
        let missingEdges = try AlignmentQAEngine.measureDisplacement(referenceImage: anchor, targetImage: uniform)
        #expect(missingEdges.similarity < AlignmentQAConfig().minEdgeSimilarity)
        let addedEdges = try AlignmentQAEngine.measureDisplacement(referenceImage: uniform, targetImage: anchor)
        #expect(addedEdges.similarity < AlignmentQAConfig().minEdgeSimilarity)
    }

    @Test("Rigid translation preserves interior pixels and extends only exposed borders")
    func rigidTranslationPreservesPixels() throws {
        let width = 5
        let height = 4
        let rgba = (0..<(width * height)).flatMap { index -> [UInt8] in
            [UInt8(index * 12), 30, 80, 255]
        }
        let original = try ImageCodec.makeCGImage(from: PixelBuffer(width: width, height: height, rgba: rgba))

        for (dx, dy) in [(2, -1), (-2, 1)] {
            let translated = try ImageCodec.shiftAndRestoreSize(original, offsetX: Double(dx), offsetY: Double(dy))
            let pixels = try ImageCodec.decodeToPixelBuffer(translated)
            #expect(pixels.width == width && pixels.height == height)
            for y in 0..<height {
                for x in 0..<width {
                    let sourceX = max(0, min(x + dx, width - 1))
                    let sourceY = max(0, min(y + dy, height - 1))
                    let source = (sourceY * width + sourceX) * 4
                    let output = (y * width + x) * 4
                    #expect(pixels.rgba[output..<(output + 4)] == rgba[source..<(source + 4)])
                }
            }
        }
    }
}
