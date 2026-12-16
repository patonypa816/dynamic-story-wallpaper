import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DynamicStoryCore

@Suite("Canvas, photo imports and exports")
struct FrameCanvasTests {
    private actor Images: ImageEditProvider {
        let identifier = "offline"
        let data: Data
        private(set) var calls = 0
        init(_ data: Data) { self.data = data }
        func generateAnchor(_ request: AnchorGenerationRequest) async throws -> GeneratedImage { reply() }
        func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage { reply() }
        private func reply() -> GeneratedImage {
            calls += 1
            return GeneratedImage(data: data, mimeType: "image/png")
        }
    }

    private func workspace() throws -> ProjectWorkspace {
        try ProjectWorkspace.initialize(
            at: FileManager.default.temporaryDirectory.appendingPathComponent("dsw-canvas-\(UUID())"),
            title: "Sizing", mode: .comic
        )
    }

    private func stripes() throws -> CGImage {
        var pixels: [UInt8] = []
        for _ in 0..<18 {
            for column in 0..<64 {
                if column < 16 { pixels += [255, 0, 0, 255] }
                else if column < 48 { pixels += [0, 255, 0, 255] }
                else { pixels += [0, 0, 255, 255] }
            }
        }
        return try ImageCodec.makeCGImage(from: PixelBuffer(width: 64, height: 18, rgba: pixels))
    }

    @Test("Mixed sizes identify the exact frame and prevent requests and even a comic --skip-qa export")
    func beforeDrawing() async throws {
        let ws = try workspace()
        defer { try? FileManager.default.removeItem(at: ws.rootURL) }
        let recipe = try ws.loadRecipe()
        let wide = try ImageCodec.encodePNG(stripes())
        for frame in recipe.keyframes {
            try ws.saveFrameImage(frame.id == "k04" ? wide : generationTestPNG(), for: frame.id)
        }
        let validation = RecipeValidator.validate(recipe, workspace: ws)
        let issue = try #require(validation.issues.first { $0.code == "FRAME_SIZE_MISMATCH" })
        #expect(issue.message.contains("k04") && issue.message.contains("64 × 18") && issue.message.contains("32 × 18"))
        let canvas = FrameCanvas(workspace: ws, recipe: recipe)
        #expect(!canvas.isComplete && canvas.conflicts == ["k04"])
        let service = Images(wide)
        await #expect(throws: ProviderError.self) {
            _ = try await GenerationOrchestrator.generate(workspace: ws, provider: service, targetFrameID: "k01")
        }
        #expect(await service.calls == 0)
        #expect(throws: HEICError.self) { _ = try HEICPacker.pack(workspace: ws, skipQA: true) }
        try canvas.fitConflicts(in: ws)
        #expect(FrameCanvas(workspace: ws, recipe: recipe).isComplete)
        let saved = try #require(ws.resolveFrameURL(for: "k04"))
        let pixels = try ImageCodec.loadPixelBuffer(at: saved).1.rgba
        #expect(Array(pixels.prefix(4)) == [0, 255, 0, 255])
        #expect(Array(pixels.suffix(4)) == [0, 255, 0, 255])
        let history = try #require(ws.listHistory(for: "k04").first)
        #expect(try Data(contentsOf: history.url) == wide)
        #expect(throws: ProviderError.self) { try canvas.fitConflicts(in: ws) }
    }

    @Test("Mismatched AI edits preserve both original versions. Only an approved fit replaces the current frame.",
          arguments: [true, false])
    func afterDrawing(fit: Bool) async throws {
        let ws = try workspace()
        defer { try? FileManager.default.removeItem(at: ws.rootURL) }
        let original = try generationTestPNG()
        let candidate = try ImageCodec.encodePNG(stripes())
        try ws.saveFrameImage(original, for: "k01")
        let service = Images(candidate)
        do {
            _ = try await GenerationOrchestrator.generate(workspace: ws, provider: service,
                targetFrameID: "k01", canvasPolicy: fit ? .fit : .strict)
            #expect(fit)
        } catch let error as ProviderError {
            #expect(!fit)
            #expect(error.localizedDescription.contains("history/k01/"))
        }
        #expect(await service.calls == 1)
        let live = try #require(ws.resolveFrameURL(for: "k01"))
        let history = try ws.listHistory(for: "k01").map { try Data(contentsOf: $0.url) }
        #expect(history.contains(candidate))
        #expect(history.contains(original) == fit)
        #expect((try Data(contentsOf: live) != original) == fit)
        #expect(try FrameSize.read(at: live) == FrameSize(width: 32, height: 18))
    }

    @Test("Corrupt provider data never replaces a good frame and unreadable on-disk images stop preflight")
    func unreadable() async throws {
        let ws = try workspace()
        defer { try? FileManager.default.removeItem(at: ws.rootURL) }
        let original = try generationTestPNG()
        let broken = Data("unreadable".utf8)
        let saved = try ws.saveFrameImage(original, for: "k01")
        let service = Images(broken)
        await #expect(throws: ProviderError.self) {
            _ = try await GenerationOrchestrator.generate(workspace: ws, provider: service, targetFrameID: "k01")
        }
        #expect(try Data(contentsOf: saved.frameURL) == original)
        try ws.saveFrameImage(broken, for: "k02")
        #expect(try FrameCanvas(workspace: ws, recipe: ws.loadRecipe()).unreadable == ["k02"])
        await #expect(throws: ProviderError.self) {
            _ = try await GenerationOrchestrator.generate(workspace: ws, provider: service)
        }
        #expect(await service.calls == 1)
    }

    @Test("Rotated phone photos use display dimensions during checks and full-size decoding")
    func rotation() throws {
        let ws = try workspace()
        defer { try? FileManager.default.removeItem(at: ws.rootURL) }
        let file = ws.framesDirectory.appendingPathComponent("k01.jpg")
        let dest = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try stripes(), [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        #expect(try FrameSize.read(at: file) == FrameSize(width: 18, height: 64))
        let decoded = try ImageCodec.loadCGImage(at: file)
        #expect(decoded.width == 18 && decoded.height == 64)
    }

    @Test("Cached QA badges expire after a replacement and a directory is never a history version")
    func localSafety() throws {
        let ws = try workspace()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: ws.rootURL) }
        let recipe = try ws.loadRecipe()
        try ws.saveFrameImage(generationTestPNG(), for: "k01")
        let report = try AlignmentQAEngine.evaluate(workspace: ws)
        try ws.saveQAReport(report)
        #expect(ws.recentQAReport(for: recipe) != nil)
        let saved = try ws.saveFrameImage(generationTestPNG(80), for: "k01")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: saved.frameURL.path)
        #expect(ws.recentQAReport(for: recipe) == nil)
        let dir = ws.historyDirectory.appendingPathComponent("k01/folder.png")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        let version = HistoryVersion(frameID: "k01", filename: "folder.png", url: dir, createdAt: Date())
        #expect(try ws.listHistory(for: "k01").count == 1)
        #expect(throws: WorkspaceError.self) { try ws.deleteHistory(version) }
        #expect(fm.fileExists(atPath: dir.path))
        let old = try #require(ws.listHistory(for: "k01").first)
        try ws.deleteHistory(old)
        #expect(try ws.listHistory(for: "k01").isEmpty)
    }
}
