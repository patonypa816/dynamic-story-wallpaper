import Foundation
import Testing
@testable import DynamicStoryCore

@Test("TimeOfDay parses, formats, and supports overnight TimeRange")
func timeOfDayAndRange() throws {
    let morning = try TimeOfDay(parsing: "08:30")
    #expect(morning.hour == 8)
    #expect(morning.minute == 30)
    #expect(morning.minutesSinceMidnight == 510)
    #expect(morning.formatted == "08:30")
    #expect(abs(morning.normalizedFraction - (510.0 / 1440.0)) < 1e-9)

    let night = TimeRange(start: try TimeOfDay(hour: 20, minute: 0), end: try TimeOfDay(hour: 8, minute: 0))
    #expect(night.contains(try TimeOfDay(hour: 23, minute: 30)))
    #expect(night.contains(try TimeOfDay(hour: 0, minute: 0)))
    #expect(night.contains(try TimeOfDay(hour: 7, minute: 59)))
    #expect(!night.contains(try TimeOfDay(hour: 8, minute: 0)))
    #expect(!night.contains(try TimeOfDay(hour: 13, minute: 30)))

    #expect(throws: RecipeError.self) {
        _ = try TimeOfDay(parsing: "25:00")
    }
    #expect(throws: RecipeError.self) {
        _ = try TimeOfDay(parsing: "8:30")
    }
}

@Test("Default lighting and comic templates pass RecipeValidator")
func defaultTemplatesValidate() {
    let lighting = Recipe.defaultTemplate(title: "Mountain Light", mode: .lighting)
    let lightingReport = RecipeValidator.validate(lighting)
    #expect(lightingReport.isValid)
    #expect(lightingReport.issues.filter { $0.severity == .error }.isEmpty)

    let comic = Recipe.defaultTemplate(title: "Window Cat", mode: .comic)
    let comicReport = RecipeValidator.validate(comic)
    #expect(comicReport.isValid)
    #expect(comicReport.issues.filter { $0.severity == .error }.isEmpty)
}

@Test("RecipeValidator flags comic frame mismatch, duplicate IDs, and duplicate times")
func validatorCatchesInvalidRecipe() throws {
    var recipe = Recipe.defaultTemplate(title: "Broken Comic", mode: .comic)
    recipe.schedule.targetFrameCount = 24
    recipe.keyframes[1].id = recipe.keyframes[0].id
    recipe.keyframes[2].time = recipe.keyframes[0].time

    let report = RecipeValidator.validate(recipe)
    #expect(!report.isValid)
    let codes = Set(report.issues.map(\.code))
    #expect(codes.contains("COMIC_FRAME_COUNT_MISMATCH"))
    #expect(throws: HEICError.self) { _ = try TimelinePlanner.plan(for: recipe) }
    #expect(codes.contains("DUPLICATE_KEYFRAME_ID"))
    #expect(codes.contains("DUPLICATE_KEYFRAME_TIME"))
}

@Test("Frame IDs cannot alias a single image on case-insensitive volumes")
func caseOnlyFrameCollision() throws {
    var recipe = Recipe.defaultTemplate(title: "Case", mode: .comic)
    recipe.keyframes[1].id = recipe.keyframes[0].id.uppercased()
    let report = RecipeValidator.validate(recipe)
    #expect(!report.isValid)
    #expect(report.issues.contains { $0.code == "DUPLICATE_KEYFRAME_ID" })
    #expect(throws: HEICError.self) { _ = try TimelinePlanner.plan(for: recipe) }
}

@Test("Previews and packed wallpapers cannot overwrite active inputs and history")
func protectArtworkFromExport() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("dsw-art-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let ws = try ProjectWorkspace.initialize(at: root, title: "Art", mode: .comic)
    var recipe = try ws.loadRecipe()
    recipe.references = ReferenceAssetsConfig(anchorImage: "previews/anchor.png",
                                             characterSheets: ["output/reference.heic"])
    let original = Data("original".utf8)
    let active = ws.framesDirectory.appendingPathComponent("k01.heic")
    try original.write(to: active)
    let alias = root.appendingPathComponent("linked")
    try fm.createSymbolicLink(at: alias, withDestinationURL: ws.framesDirectory)
    for path in ["frames/k01.heic", "linked/k01.heic", "history/k01/old.png", "references/photo.png",
                 "previews/anchor.png", "output/reference.heic"] {
        let url = root.appendingPathComponent(path)
        #expect(throws: WorkspaceError.self) { try ws.checkArtworkOutput(url, recipe: recipe) }
    }
    #expect(throws: WorkspaceError.self) { _ = try HEICPacker.pack(workspace: ws, outputURL: active) }
    #expect(try Data(contentsOf: active) == original)
    try ws.checkArtworkOutput(ws.outputDirectory.appendingPathComponent("test.heic"), recipe: recipe)
    try ws.checkArtworkOutput(ws.previewsDirectory.appendingPathComponent("test.png"), recipe: recipe)
}

@Test("ProjectWorkspace initializes, archives overwritten frames to history, restores, and exports sanitized recipe")
func workspaceLifecycleAndHistory() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("dsw-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let ws = try ProjectWorkspace.initialize(at: tempDir, title: "Cat Story", mode: .comic)
    #expect(FileManager.default.fileExists(atPath: ws.recipeURL.path))
    #expect(FileManager.default.fileExists(atPath: ws.framesDirectory.path))
    #expect(FileManager.default.fileExists(atPath: ws.historyDirectory.path))
    #expect(FileManager.default.fileExists(atPath: ws.referencesDirectory.path))
    #expect(FileManager.default.fileExists(atPath: ws.previewsDirectory.path))
    #expect(FileManager.default.fileExists(atPath: ws.outputDirectory.path))

    // Open via project.json path directly
    let reopened = try ProjectWorkspace.open(at: ws.recipeURL)
    #expect(reopened.rootURL == ws.rootURL)

    // Save v1 then overwrite with v2 -> v1 must be archived
    let v1Data = Data("frame-v1".utf8)
    let v2Data = Data("frame-v2".utf8)
    let save1 = try ws.saveFrameImage(v1Data, for: "k01")
    #expect(save1.archivedPreviousURL == nil)

    let save2 = try ws.saveFrameImage(v2Data, for: "k01")
    #expect(save2.archivedPreviousURL != nil)
    #expect(try Data(contentsOf: save2.frameURL) == v2Data)

    let history = try ws.listHistory(for: "k01")
    #expect(history.count == 1)
    #expect(try Data(contentsOf: history[0].url) == v1Data)

    // Restore v1 -> current v2 is archived and live frame returns to v1
    let restored = try ws.restoreHistory(history[0], for: "k01")
    #expect(restored.archivedPreviousURL != nil)
    #expect(try Data(contentsOf: restored.frameURL) == v1Data)
    #expect(try ws.listHistory(for: "k01").count == 2)

    // Import reference image & verify exportSanitized strips it
    let refSource = tempDir.appendingPathComponent("source_photo.png")
    try Data("photo".utf8).write(to: refSource)
    let relPath = try ws.importReferenceImage(from: refSource, role: .anchor)
    #expect(relPath == "references/anchor.png")

    var recipe = try ws.loadRecipe()
    recipe.references = ReferenceAssetsConfig(anchorImage: relPath, characterSheets: [])
    try ws.saveRecipe(recipe)
    let sanitized = recipe.exportSanitized()
    #expect(sanitized.references == nil)
}
