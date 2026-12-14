import CoreGraphics
import Foundation
import Testing
@testable import DynamicStoryCore

private func makeSyntheticScene(
    width: Int = 320,
    height: Int = 180,
    shiftX: Int = 0,
    shiftY: Int = 0,
    brightness: CGFloat = 1.0,
    corruptStructure: Bool = false
) throws -> CGImage {
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: ImageCodec.srgbColorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw ImagingError.failedToCreateContext(width, height)
    }

    // Background sky
    ctx.setFillColor(CGColor(red: 0.15 * brightness, green: 0.25 * brightness, blue: 0.45 * brightness, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    if corruptStructure {
        // Completely unrelated diagonal stripes to simulate structural drift
        ctx.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 1))
        for i in stride(from: 0, to: width, by: 24) {
            ctx.fill(CGRect(x: i, y: (i * 3) % height, width: 10, height: 60))
        }
    } else {
        // Distinct architectural rectangles shifted by (shiftX, shiftY) in top-left image coordinates
        let cgShiftY = -shiftY
        ctx.setFillColor(CGColor(red: 0.85 * brightness, green: 0.70 * brightness, blue: 0.40 * brightness, alpha: 1))
        ctx.fill(CGRect(x: 50 + shiftX, y: 30 + cgShiftY, width: 70, height: 100))

        ctx.setFillColor(CGColor(red: 0.30 * brightness, green: 0.80 * brightness, blue: 0.55 * brightness, alpha: 1))
        ctx.fill(CGRect(x: 170 + shiftX, y: 50 + cgShiftY, width: 90, height: 70))

        ctx.setFillColor(CGColor(red: 0.95 * brightness, green: 0.95 * brightness, blue: 0.95 * brightness, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 120 + shiftX, y: 110 + cgShiftY, width: 32, height: 32))
    }

    guard let img = ctx.makeImage() else {
        throw ImagingError.failedToCreateImage
    }
    return img
}

@Test("LinearRGBBlender preserves physically brighter linear midpoint than naive sRGB")
func linearRGBBlendAccuracy() throws {
    let black = PixelBuffer(width: 4, height: 4, rgba: Array(repeating: 0, count: 4 * 4 * 4))
    let whiteBytes = [UInt8](repeating: 255, count: 4 * 4 * 4)
    let white = PixelBuffer(width: 4, height: 4, rgba: whiteBytes)

    let mid = try LinearRGBBlender.blend(black, white, weight: 0.5)
    let midBuf = try ImageCodec.decodeToPixelBuffer(mid)
    // Linear 0.5 corresponds to ~188 in sRGB (naive sRGB would produce ~128).
    let r = midBuf.rgba[0]
    #expect(r >= 184 && r <= 191)
}

@Test("AlignmentQAEngine classifies aligned, small rigid shift, auto-align, and structural rejection")
func alignmentQATieredPolicy() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("dsw-qa-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let ws = try ProjectWorkspace.initialize(at: tempDir, title: "QA Test", mode: .lighting)
    let recipe = try ws.loadRecipe()

    let anchorImg = try makeSyntheticScene(shiftX: 0, shiftY: 0, brightness: 1.0)
    let alignedDimImg = try makeSyntheticScene(shiftX: 0, shiftY: 0, brightness: 0.55)
    let shiftedImg = try makeSyntheticScene(shiftX: 3, shiftY: -2, brightness: 0.8)
    let driftedImg = try makeSyntheticScene(corruptStructure: true)

    _ = try ws.saveFrameImage(try ImageCodec.encodePNG(anchorImg), for: recipe.keyframes[0].id)
    _ = try ws.saveFrameImage(try ImageCodec.encodePNG(alignedDimImg), for: recipe.keyframes[1].id)
    _ = try ws.saveFrameImage(try ImageCodec.encodePNG(shiftedImg), for: recipe.keyframes[2].id)
    _ = try ws.saveFrameImage(try ImageCodec.encodePNG(driftedImg), for: recipe.keyframes[3].id)

    let reportNoFix = try AlignmentQAEngine.evaluate(workspace: ws, autoAlign: false)
    #expect(!reportNoFix.passed)
    #expect(reportNoFix.frames[0].status == .passed)
    #expect(reportNoFix.frames[1].status == .passed)
    #expect(reportNoFix.frames[2].status == .needsAutoAlign)
    #expect(abs(reportNoFix.frames[2].offsetX - 3.0) <= 1.0)
    #expect(abs(reportNoFix.frames[2].offsetY - (-2.0)) <= 1.0)
    #expect(reportNoFix.frames[3].status == .rejected)

    // Replace frame 3 with a valid dark scene, then verify auto-align repairs frame 2 & archives original
    let fixedNight = try makeSyntheticScene(shiftX: 0, shiftY: 0, brightness: 0.35)
    _ = try ws.saveFrameImage(try ImageCodec.encodePNG(fixedNight), for: recipe.keyframes[3].id)

    let reportAutoFixed = try AlignmentQAEngine.evaluate(workspace: ws, autoAlign: true)
    #expect(reportAutoFixed.passed)
    #expect(reportAutoFixed.autoAlignedCount == 1)
    #expect(reportAutoFixed.frames[2].status == .autoAligned)
    #expect(try ws.listHistory(for: recipe.keyframes[2].id).count == 1)
}

@Test("HEICPacker packs lighting and comic pipelines with verifiable apple_desktop:h24 metadata")
func heicPackAndInspectRoundTrip() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("dsw-heic-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 1. Lighting pipeline (4 keyframes -> 12 interpolated frames)
    let lightingDir = tempDir.appendingPathComponent("lighting", isDirectory: true)
    let lws = try ProjectWorkspace.initialize(at: lightingDir, title: "Sunset", mode: .lighting)
    var lRecipe = try lws.loadRecipe()
    lRecipe.schedule.targetFrameCount = 12
    try lws.saveRecipe(lRecipe)

    for (idx, kf) in lRecipe.keyframes.enumerated() {
        let img = try makeSyntheticScene(brightness: 0.4 + 0.2 * CGFloat(idx))
        _ = try lws.saveFrameImage(try ImageCodec.encodePNG(img), for: kf.id)
    }

    let lResult = try HEICPacker.pack(workspace: lws)
    #expect(lResult.frameCount == 12)
    #expect(lResult.width == 320 && lResult.height == 180)
    #expect(lResult.inspection.h24 != nil)
    #expect(lResult.inspection.h24?.lightFrameIndex == 0)
    #expect((lResult.inspection.h24?.timeEntries.count ?? 0) >= 12)

    // 2. Comic pipeline (8 independent panels, no blending)
    let comicDir = tempDir.appendingPathComponent("comic", isDirectory: true)
    let cws = try ProjectWorkspace.initialize(at: comicDir, title: "Cat Comic", mode: .comic)
    let cRecipe = try cws.loadRecipe()
    for (idx, kf) in cRecipe.keyframes.enumerated() {
        // Deliberately shift subjects across panels; comic mode must allow moving characters.
        let img = try makeSyntheticScene(shiftX: idx * 5, shiftY: 0, brightness: 0.5 + 0.05 * CGFloat(idx))
        _ = try cws.saveFrameImage(try ImageCodec.encodePNG(img), for: kf.id)
    }

    let cResult = try HEICPacker.pack(workspace: cws)
    #expect(cResult.frameCount == cRecipe.keyframes.count)
    #expect(cResult.inspection.h24?.timeEntries.count ?? 0 >= cRecipe.keyframes.count)

    // 3. Contact sheet & safe-area preview rendering
    let entries = try cRecipe.keyframes.map { kf in
        ContactSheetEntry(
            frameID: kf.id,
            timeLabel: kf.time.formatted,
            status: .passed,
            image: try ImageCodec.loadCGImage(at: cws.resolveFrameURL(for: kf.id)!)
        )
    }
    let sheet = try PreviewRenderer.renderContactSheet(entries: entries, title: cRecipe.title, includeSafeArea: true)
    #expect(sheet.width == 2400)
    #expect(sheet.height > 400)
}

@Test("HEICPacker supports native apple_desktop:solar driver and HEICInspector decodes solar positions")
func heicSolarRoundTrip() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("dsw-solar-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let ws = try ProjectWorkspace.initialize(at: tempDir, title: "Solar Mountain", mode: .lighting)
    var recipe = try ws.loadRecipe()
    recipe.schedule.driver = .solar
    recipe.schedule.targetFrameCount = 8
    recipe.keyframes[0].solarPhase = .sunrise
    recipe.keyframes[1].solarPhase = .noon
    recipe.keyframes[2].solarPhase = .sunset
    recipe.keyframes[3].solarPhase = .night
    try ws.saveRecipe(recipe)

    for (idx, kf) in recipe.keyframes.enumerated() {
        let img = try makeSyntheticScene(brightness: 0.45 + 0.15 * CGFloat(idx))
        _ = try ws.saveFrameImage(try ImageCodec.encodePNG(img), for: kf.id)
    }

    let result = try HEICPacker.pack(workspace: ws)
    #expect(result.frameCount == 8)
    #expect(result.inspection.h24 == nil)
    let solar = try #require(result.inspection.solar)
    #expect(solar.lightFrameIndex == 0)
    #expect(solar.solarEntries.count == 8)
}

@Test("TimelinePlanner.sample supports smoothstep lighting scrub, night plateau, and zero-blend comic cuts")
func timelineLiveSampling() throws {
    var lighting = Recipe.defaultTemplate(title: "Scrub Lighting", mode: .lighting)
    lighting.keyframes = [
        KeyframeSpec(id: "k1", time: try TimeOfDay(hour: 10, minute: 0), light: "Morning", action: "A"),
        KeyframeSpec(id: "k2", time: try TimeOfDay(hour: 14, minute: 0), light: "Noon", action: "B"),
        KeyframeSpec(id: "k3", time: try TimeOfDay(hour: 20, minute: 0), light: "Night", action: "C"),
    ]
    lighting.schedule.nightRange = TimeRange(
        start: try TimeOfDay(hour: 20, minute: 0),
        end: try TimeOfDay(hour: 8, minute: 0)
    )

    // Exact keyframe hit -> weight 0
    let atTen = try #require(TimelinePlanner.sample(at: 10 * 60.0, in: lighting))
    #expect(atTen.fromFrameID == "k1")
    #expect(atTen.toFrameID == "k1")
    #expect(atTen.weight == 0.0)
    #expect(atTen.activeFrameID == "k1")

    // Exact midpoint between 10:00 and 14:00 -> weight 0.5
    let atNoon = try #require(TimelinePlanner.sample(at: 12 * 60.0, in: lighting))
    #expect(atNoon.fromFrameID == "k1")
    #expect(atNoon.toFrameID == "k2")
    #expect(abs(atNoon.weight - 0.5) < 0.0001)
    #expect(atNoon.activeFrameID == "k2")

    // Pure night plateau at 02:00 AM -> holds k3 without fading into morning early
    let atTwoAM = try #require(TimelinePlanner.sample(at: 2 * 60.0, in: lighting))
    #expect(atTwoAM.fromFrameID == "k3")
    #expect(atTwoAM.toFrameID == "k3")
    #expect(atTwoAM.weight == 0.0)

    // Dawn ramp between nightRange.end (08:00) and k1 (10:00) at 09:00 -> smooth midpoint 0.5
    let atNineAM = try #require(TimelinePlanner.sample(at: 9 * 60.0, in: lighting))
    #expect(atNineAM.fromFrameID == "k3")
    #expect(atNineAM.toFrameID == "k1")
    #expect(abs(atNineAM.weight - 0.5) < 0.0001)

    // Night plateau when first keyframe equals nightRange.end (e.g. 08:00) -> holds pure night at 02:00 & 07:59
    var exactDawnEnd = lighting
    exactDawnEnd.keyframes[0].time = try TimeOfDay(hour: 8, minute: 0)
    let exactAtTwoAM = try #require(TimelinePlanner.sample(at: 2 * 60.0, in: exactDawnEnd))
    #expect(exactAtTwoAM.fromFrameID == "k3")
    #expect(exactAtTwoAM.toFrameID == "k3")
    #expect(exactAtTwoAM.weight == 0.0)

    let exactAtSevenFiftyNine = try #require(TimelinePlanner.sample(at: 7 * 60.0 + 59.5, in: exactDawnEnd))
    #expect(exactAtSevenFiftyNine.fromFrameID == "k3")
    #expect(exactAtSevenFiftyNine.weight == 0.0)

    let exactAtEight = try #require(TimelinePlanner.sample(at: 8 * 60.0, in: exactDawnEnd))
    #expect(exactAtEight.fromFrameID == "k1")
    #expect(exactAtEight.weight == 0.0)

    // Continuity when last keyframe is before nightRange.start (e.g. 18:00): no discontinuous snap at 20:00
    var earlyLast = lighting
    earlyLast.keyframes[2].time = try TimeOfDay(hour: 18, minute: 0)
    let beforeNightStart = try #require(TimelinePlanner.sample(at: 19 * 60.0 + 59.0, in: earlyLast))
    let atNightStart = try #require(TimelinePlanner.sample(at: 20 * 60.0 + 1.0, in: earlyLast))
    #expect(atNightStart.weight >= beforeNightStart.weight)

    // Negative & >1440 wrap-around safety
    let wrappedNeg = try #require(TimelinePlanner.sample(at: -60.0, in: lighting)) // 23:00
    #expect(wrappedNeg.fromFrameID == "k3")
    #expect(wrappedNeg.weight == 0.0)

    // Comic mode iron rule: strictly zero pixel blending
    var comic = Recipe.defaultTemplate(title: "Scrub Comic", mode: .comic)
    comic.keyframes = lighting.keyframes
    let comicMid = try #require(TimelinePlanner.sample(at: 12 * 60.0, in: comic))
    #expect(comicMid.fromFrameID == "k1")
    #expect(comicMid.toFrameID == "k1")
    #expect(comicMid.weight == 0.0)
    #expect(comicMid.activeFrameID == "k1")

    let comicAfterMidnight = try #require(TimelinePlanner.sample(at: 1 * 60.0, in: comic))
    #expect(comicAfterMidnight.fromFrameID == "k3")
    #expect(comicAfterMidnight.weight == 0.0)

    // Edge cases: empty & single keyframe
    var empty = lighting
    empty.keyframes = []
    #expect(TimelinePlanner.sample(at: 600, in: empty) == nil)

    let single = lighting
    var singleCopy = single
    singleCopy.keyframes = [lighting.keyframes[0]]
    let one = try #require(TimelinePlanner.sample(at: 900, in: singleCopy))
    #expect(one.fromFrameID == "k1")
    #expect(one.weight == 0.0)

    // When holdNightPlateau is false, lighting mode interpolates continuously across all 24 hours
    var full24 = lighting
    full24.schedule.holdNightPlateau = false
    full24.schedule.targetFrameCount = 24
    let full24At2AM = try #require(TimelinePlanner.sample(at: 2 * 60.0, in: full24))
    #expect(full24At2AM.fromFrameID == "k3")
    #expect(full24At2AM.toFrameID == "k1")
    #expect(full24At2AM.weight > 0.1 && full24At2AM.weight < 0.9)

    let full24Plan = try TimelinePlanner.plan(for: full24)
    #expect(full24Plan.frames.count == 24)
    #expect(full24Plan.frames.contains(where: { $0.time.hour == 2 }))
}

@Test("The exported lighting samples match the scrubber, including dawn and custom static covers")
func lightingPlanFollowsPreview() throws {
    for driver in [ScheduleDriver.time, .solar] {
        var recipe = Recipe.defaultTemplate(title: "Dawn", mode: .lighting)
        recipe.schedule.driver = driver
        recipe.schedule.darkAppearanceFrame = try TimeOfDay(parsing: "17:30")
        let plan = try TimelinePlanner.plan(for: recipe)
        let dawn = try #require(plan.frames.first { $0.time == recipe.schedule.nightRange.end })
        #expect(dawn.fromFrameID == "k04_night")
        #expect(dawn.weight == 0)
        #expect(plan.frames[plan.lightAppearanceFrameIndex].time == recipe.schedule.lightAppearanceFrame)
        #expect(plan.frames[plan.darkAppearanceFrameIndex].time == recipe.schedule.darkAppearanceFrame)
        #expect(plan.frames.count == 24)
        for frame in plan.frames {
            let sample = try #require(TimelinePlanner.sample(at: Double(frame.time.minutesSinceMidnight), in: recipe))
            #expect(frame.fromFrameID == sample.fromFrameID)
            #expect(frame.toFrameID == sample.toFrameID)
            #expect(frame.weight == sample.weight)
        }
        let midnight = try #require(plan.timeEntries.first { $0.timeFraction == 0 })
        #expect(plan.frames[midnight.frameIndex].fromFrameID == "k04_night")
        #expect(midnight.frameIndex != plan.darkAppearanceFrameIndex)
    }
}

@Test("Explicit night scenes and solar phase keyframes survive export sampling")
func lightingPlanPreservesKeyframes() throws {
    var recipe = Recipe.defaultTemplate(title: "Moon", mode: .lighting)
    recipe.schedule.driver = .solar
    recipe.keyframes[0].solarPhase = .morning
    let afterMidnight = try TimeOfDay(parsing: "02:15")
    recipe.keyframes.append(KeyframeSpec(id: "moon", time: afterMidnight, light: "Moon", action: ""))
    let plan = try TimelinePlanner.plan(for: recipe)
    #expect(plan.frames.count == 24)
    for kf in recipe.keyframes {
        #expect(plan.frames.contains { $0.time == kf.time && $0.fromFrameID == kf.id && $0.toFrameID == kf.id })
    }
    let morning = try #require(plan.frames.first { $0.time == recipe.keyframes[0].time })
    let position = try #require(plan.solarEntries.first { $0.frameIndex == morning.index })
    #expect(position.altitude == SolarPhase.morning.solarCoordinates.altitude)
    #expect(position.azimuth == SolarPhase.morning.solarCoordinates.azimuth)
}

@Test("Repacking only replaces the previous HEIC once the new file passes inspection")
func heicRepackPreservesPriorOutput() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-repack-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let ws = try ProjectWorkspace.initialize(at: dir, title: "Repack", mode: .lighting)
    var recipe = try ws.loadRecipe()
    recipe.schedule.targetFrameCount = 6
    try ws.saveRecipe(recipe)
    let image = try ImageCodec.encodePNG(makeSyntheticScene())
    for frame in recipe.keyframes { try ws.saveFrameImage(image, for: frame.id) }
    let output = ws.defaultOutputHEICURL(for: recipe)
    let previous = Data("previous export".utf8)
    try previous.write(to: output)
    let packed = try HEICPacker.pack(workspace: ws) { _, _, _ in
        #expect((try? Data(contentsOf: output)) == previous)
    }
    let report = try HEICInspector.inspect(url: output)
    #expect(report == packed.inspection)
    #expect(report.filePath == output.path)
    let plan = try TimelinePlanner.plan(for: recipe)
    #expect(report.h24?.timeEntries == plan.timeEntries)
    #expect(report.frameCount == plan.frames.count)
    #expect(try FileManager.default.contentsOfDirectory(atPath: ws.outputDirectory.path) == [output.lastPathComponent])

    // A readable file of the right size and frame count still needs the exact schedule and covers.
    let staged = dir.appendingPathComponent("candidate.heic")
    try FileManager.default.copyItem(at: output, to: staged)
    try previous.write(to: output)
    for driver in [ScheduleDriver.time, .solar] {
        recipe.schedule.darkAppearanceFrame = recipe.keyframes[1].time
        recipe.schedule.driver = driver
        let different = try TimelinePlanner.plan(for: recipe)
        #expect(throws: HEICError.self) {
            try HEICPacker.verifyAndCommit(staged: staged, to: output, plan: different, width: 320, height: 180)
        }
        #expect(try Data(contentsOf: output) == previous)
    }
}

@Test("A lighting export cannot bypass failed alignment or overwrite the previous file")
func lightingExportAlwaysChecksAlignment() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-reject-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let ws = try ProjectWorkspace.initialize(at: dir, title: "Reject", mode: .lighting)
    var recipe = try ws.loadRecipe()
    recipe.schedule.targetFrameCount = 4
    try ws.saveRecipe(recipe)
    for (index, frame) in recipe.keyframes.enumerated() {
        let image = try makeSyntheticScene(corruptStructure: index == 2)
        try ws.saveFrameImage(ImageCodec.encodePNG(image), for: frame.id)
    }
    let output = ws.defaultOutputHEICURL(for: recipe)
    let previous = Data("keep".utf8)
    try previous.write(to: output)
    do {
        _ = try HEICPacker.pack(workspace: ws, skipQA: true)
        Issue.record("A drifting lighting frame was exported")
    } catch HEICError.qaFailed(let report) {
        #expect(report.rejectedCount == 1)
    }
    let untouched = try Data(contentsOf: output)
    #expect(untouched == previous)
}
