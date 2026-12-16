import CoreGraphics
import Foundation

private struct SendablePointer<T>: @unchecked Sendable {
    let raw: UnsafePointer<T>
}

private struct SendableMutablePointer<T>: @unchecked Sendable {
    let raw: UnsafeMutablePointer<T>
}

/// High-speed multi-core sRGB <-> Linear Light RGB frame blender.
public enum LinearRGBBlender {
    private static let linearLutSize = 4096

    private static let srgbToLinear: [Float] = (0..<256).map { i in
        let c = Float(i) / 255.0
        return c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
    }

    private static let linearToSrgb: [UInt8] = (0...linearLutSize).map { i in
        let l = Float(i) / Float(linearLutSize)
        let s = l <= 0.0031308 ? (12.92 * l) : (1.055 * pow(l, 1.0 / 2.4) - 0.055)
        let clamped = max(0.0, min(1.0, s))
        return UInt8((clamped * 255.0 + 0.5).rounded(.down))
    }

    public static func blend(_ a: PixelBuffer, _ b: PixelBuffer, weight: Double) throws -> CGImage {
        guard a.width == b.width && a.height == b.height else {
            throw ImagingError.dimensionMismatch(
                expected: (a.width, a.height),
                actual: (b.width, b.height),
                frameID: "blend"
            )
        }
        let w = a.width
        let h = a.height
        let rowBytes = w * 4
        let wb = Float(max(0.0, min(1.0, weight)))
        let wa = 1.0 - wb
        let lutMax = linearLutSize
        let scale = Float(lutMax)

        var out = [UInt8](repeating: 255, count: h * rowBytes)
        a.rgba.withUnsafeBufferPointer { ptrA in
            b.rgba.withUnsafeBufferPointer { ptrB in
                out.withUnsafeMutableBufferPointer { ptrOut in
                    srgbToLinear.withUnsafeBufferPointer { toLin in
                        linearToSrgb.withUnsafeBufferPointer { toSrgb in
                            let baseA = SendablePointer(raw: ptrA.baseAddress!)
                            let baseB = SendablePointer(raw: ptrB.baseAddress!)
                            let baseOut = SendableMutablePointer(raw: ptrOut.baseAddress!)
                            let baseToLin = SendablePointer(raw: toLin.baseAddress!)
                            let baseToSrgb = SendablePointer(raw: toSrgb.baseAddress!)

                            DispatchQueue.concurrentPerform(iterations: h) { y in
                                let pA = baseA.raw
                                let pB = baseB.raw
                                let pOut = baseOut.raw
                                let pToLin = baseToLin.raw
                                let pToSrgb = baseToSrgb.raw
                                var i = y * rowBytes
                                let end = i + rowBytes
                                while i < end {
                                    let lr = wa * pToLin[Int(pA[i])]     + wb * pToLin[Int(pB[i])]
                                    let lg = wa * pToLin[Int(pA[i + 1])] + wb * pToLin[Int(pB[i + 1])]
                                    let lb = wa * pToLin[Int(pA[i + 2])] + wb * pToLin[Int(pB[i + 2])]
                                    pOut[i]     = pToSrgb[min(lutMax, max(0, Int(lr * scale + 0.5)))]
                                    pOut[i + 1] = pToSrgb[min(lutMax, max(0, Int(lg * scale + 0.5)))]
                                    pOut[i + 2] = pToSrgb[min(lutMax, max(0, Int(lb * scale + 0.5)))]
                                    pOut[i + 3] = 255
                                    i += 4
                                }
                            }
                        }
                    }
                }
            }
        }

        return try ImageCodec.makeCGImage(from: PixelBuffer(width: w, height: h, rgba: out))
    }
}

public struct RenderFramePlan: Sendable, Hashable, Codable {
    public let index: Int
    public let time: TimeOfDay
    public let label: String
    public let fromFrameID: String
    public let toFrameID: String
    public let weight: Double

    public init(
        index: Int,
        time: TimeOfDay,
        label: String,
        fromFrameID: String,
        toFrameID: String,
        weight: Double
    ) {
        self.index = index
        self.time = time
        self.label = label
        self.fromFrameID = fromFrameID
        self.toFrameID = toFrameID
        self.weight = weight
    }
}

public struct H24TimeEntry: Sendable, Hashable, Codable {
    public let frameIndex: Int
    public let timeFraction: Double

    public init(frameIndex: Int, timeFraction: Double) {
        self.frameIndex = frameIndex
        self.timeFraction = timeFraction
    }
}

public struct SolarEntry: Sendable, Hashable, Codable {
    public let frameIndex: Int
    public let altitude: Double
    public let azimuth: Double

    public init(frameIndex: Int, altitude: Double, azimuth: Double) {
        self.frameIndex = frameIndex
        self.altitude = altitude
        self.azimuth = azimuth
    }
}

public struct TimelinePlan: Sendable, Hashable, Codable {
    public let mode: WallpaperMode
    public let driver: ScheduleDriver
    public let frames: [RenderFramePlan]
    public let lightAppearanceFrameIndex: Int
    public let darkAppearanceFrameIndex: Int
    public let timeEntries: [H24TimeEntry]
    public let solarEntries: [SolarEntry]

    public init(
        mode: WallpaperMode,
        driver: ScheduleDriver = .time,
        frames: [RenderFramePlan],
        lightAppearanceFrameIndex: Int,
        darkAppearanceFrameIndex: Int,
        timeEntries: [H24TimeEntry],
        solarEntries: [SolarEntry] = []
    ) {
        self.mode = mode
        self.driver = driver
        self.frames = frames
        self.lightAppearanceFrameIndex = lightAppearanceFrameIndex
        self.darkAppearanceFrameIndex = darkAppearanceFrameIndex
        self.timeEntries = timeEntries
        self.solarEntries = solarEntries
    }
}

/// Live timeline sample at any continuous minute in `[0, 1440)` for interactive preview scrubbing.
public struct TimelineSample: Sendable, Hashable {
    public let minute: Double
    public let fromFrameID: String
    public let toFrameID: String
    /// Smooth interpolation weight in `[0.0, 1.0]`. Always `0.0` in `.comic` mode (strictly zero blending).
    public let weight: Double
    /// Dominant keyframe ID at this timestamp (useful for highlighting the active row in the UI).
    public let activeFrameID: String

    public init(
        minute: Double,
        fromFrameID: String,
        toFrameID: String,
        weight: Double,
        activeFrameID: String
    ) {
        self.minute = minute
        self.fromFrameID = fromFrameID
        self.toFrameID = toFrameID
        self.weight = weight
        self.activeFrameID = activeFrameID
    }
}

public enum TimelinePlanner {
    /// Evaluates the exact live frame (or smoothstep lighting blend pair) at any continuous minute in `[0, 1440)`.
    /// Strictly returns `weight == 0.0` in `.comic` mode (never blends pixels).
    public static func sample(at rawMinute: Double, in recipe: Recipe) -> TimelineSample? {
        let sorted = recipe.keyframes.sorted { $0.time < $1.time }
        guard !sorted.isEmpty, rawMinute.isFinite else { return nil }
        let minute = ((rawMinute.truncatingRemainder(dividingBy: 1440)) + 1440).truncatingRemainder(dividingBy: 1440)
        return sample(at: minute, sorted: sorted, mode: recipe.mode, night: heldNight(in: recipe))
    }

    /// Only freeze a defined night scene. An explicit scene inside the range takes precedence.
    private static func heldNight(in recipe: Recipe) -> TimeRange? {
        let night = recipe.schedule.nightRange
        guard recipe.schedule.effectiveHoldNightPlateau, night.start != night.end,
              recipe.keyframes.contains(where: { $0.time == night.start }),
              !recipe.keyframes.contains(where: { $0.time != night.start && night.contains($0.time) })
        else { return nil }
        return night
    }

    // Both playback and encoding use this sampler with sorted, nonempty keyframes.
    private static func sample(
        at minute: Double, sorted: [KeyframeSpec], mode: WallpaperMode, night: TimeRange?
    ) -> TimelineSample {
        let prevIndex = sorted.lastIndex { Double($0.time.minutesSinceMidnight) <= minute } ?? sorted.count - 1
        let prevKF = sorted[prevIndex]
        let nextKF = sorted[(prevIndex + 1) % sorted.count]
        let prevTime = Double(prevKF.time.minutesSinceMidnight)
        let nextTime = Double(nextKF.time.minutesSinceMidnight)
        let still = TimelineSample(
            minute: minute, fromFrameID: prevKF.id, toFrameID: prevKF.id,
            weight: 0, activeFrameID: prevKF.id
        )
        guard mode == .lighting, sorted.count > 1, abs(minute - prevTime) >= 0.001 else { return still }

        var span = nextTime - prevTime + (nextTime < prevTime ? 1440 : 0)
        var elapsed = minute - prevTime + (minute < prevTime ? 1440 : 0)
        if let night, prevKF.time == night.start {
            let duration = Double((night.end.minutesSinceMidnight - night.start.minutesSinceMidnight + 1440) % 1440)
            guard elapsed >= duration else { return still }
            span -= duration
            elapsed -= duration
        }

        let linearT = span > 0 ? elapsed / span : 0.0
        let clamped = max(0.0, min(1.0, linearT))
        let smooth = clamped * clamped * (3.0 - 2.0 * clamped)

        return TimelineSample(
            minute: minute,
            fromFrameID: prevKF.id,
            toFrameID: nextKF.id,
            weight: smooth,
            activeFrameID: smooth >= 0.5 ? nextKF.id : prevKF.id
        )
    }

    /// Builds the final frame schedule & `apple_desktop:h24` time table for either lighting or comic mode.
    public static func plan(for recipe: Recipe) throws -> TimelinePlan {
        let sortedKeyframes = recipe.keyframes.sorted { $0.time < $1.time }
        guard !sortedKeyframes.isEmpty else {
            throw WorkspaceError.frameNotFound("empty")
        }

        guard Set(sortedKeyframes.map { $0.id.lowercased() }).count == sortedKeyframes.count else {
            throw HEICError.invalidRecipe(RecipeValidator.validate(recipe).issues)
        }
        switch recipe.mode {
        case .comic:
            return buildComicPlan(recipe: recipe, sortedKeyframes: sortedKeyframes)
        case .lighting:
            return buildLightingPlan(recipe: recipe, sortedKeyframes: sortedKeyframes)
        }
    }

    private static func buildComicPlan(recipe: Recipe, sortedKeyframes: [KeyframeSpec]) -> TimelinePlan {
        // Place the frame closest to `lightAppearanceFrame` at index 0 so Finder shows a bright cover thumbnail.
        let lightKeyIdx = closestIndex(to: recipe.schedule.lightAppearanceFrame, in: sortedKeyframes.map(\.time))
        var ordered = sortedKeyframes
        let cover = ordered.remove(at: lightKeyIdx)
        ordered.insert(cover, at: 0)

        let frames = ordered.enumerated().map { idx, kf in
            RenderFramePlan(
                index: idx,
                time: kf.time,
                label: "\(kf.time.formatted) \(kf.id)",
                fromFrameID: kf.id,
                toFrameID: kf.id,
                weight: 0.0
            )
        }

        let darkIdx = closestIndex(to: recipe.schedule.darkAppearanceFrame, in: frames.map(\.time))
        let entries = clockEntries(for: frames)
        let driver = recipe.schedule.effectiveDriver
        let solarEntries = buildSolarEntries(frames: frames, keyframesByID: Dictionary(uniqueKeysWithValues: sortedKeyframes.map { ($0.id, $0) }))

        return TimelinePlan(
            mode: .comic,
            driver: driver,
            frames: frames,
            lightAppearanceFrameIndex: 0,
            darkAppearanceFrameIndex: darkIdx,
            timeEntries: entries,
            solarEntries: solarEntries
        )
    }

    private static func buildLightingPlan(recipe: Recipe, sortedKeyframes: [KeyframeSpec]) -> TimelinePlan {
        let night = heldNight(in: recipe)
        let target = max(recipe.schedule.targetFrameCount, sortedKeyframes.count)
        let minutes = lightingMinutes(keyframes: sortedKeyframes, target: target, night: night)
        var rawPlans = minutes.enumerated().map { idx, minute in
            let tod = TimeOfDay(minutesSinceMidnight: minute)
            let frame = sample(at: Double(minute), sorted: sortedKeyframes, mode: .lighting, night: night)
            let pct = Int((frame.weight * 100).rounded())
            let label = frame.fromFrameID == frame.toFrameID || pct == 0
                ? "\(tod.formatted) \(frame.fromFrameID) 100%"
                : "\(tod.formatted) \(frame.fromFrameID)→\(frame.toFrameID) \(pct)%"
            return RenderFramePlan(
                index: idx, time: tod, label: label, fromFrameID: frame.fromFrameID,
                toFrameID: frame.toFrameID, weight: frame.weight
            )
        }

        // Move frame closest to `lightAppearanceFrame` to index 0 as cover & Light Mode static frame.
        let lightIdx = closestIndex(to: recipe.schedule.lightAppearanceFrame, in: rawPlans.map(\.time))
        let lightPlan = rawPlans.remove(at: lightIdx)
        rawPlans.insert(lightPlan, at: 0)

        let reindexed = rawPlans.enumerated().map { idx, p in
            RenderFramePlan(
                index: idx,
                time: p.time,
                label: p.label,
                fromFrameID: p.fromFrameID,
                toFrameID: p.toFrameID,
                weight: p.weight
            )
        }

        let darkIdx = closestIndex(to: recipe.schedule.darkAppearanceFrame, in: reindexed.map(\.time))
        let entries = clockEntries(for: reindexed)
        let driver = recipe.schedule.effectiveDriver
        let solarEntries = buildSolarEntries(frames: reindexed, keyframesByID: Dictionary(uniqueKeysWithValues: sortedKeyframes.map { ($0.id, $0) }))

        return TimelinePlan(
            mode: .lighting,
            driver: driver,
            frames: reindexed,
            lightAppearanceFrameIndex: 0,
            darkAppearanceFrameIndex: darkIdx,
            timeEntries: entries,
            solarEntries: solarEntries
        )
    }

    private static func clockEntries(for frames: [RenderFramePlan]) -> [H24TimeEntry] {
        var entries = frames.map { H24TimeEntry(frameIndex: $0.index, timeFraction: $0.time.normalizedFraction) }
        entries.sort { $0.timeFraction < $1.timeFraction }
        // Midnight continues the previous evening, independently of both static covers.
        if entries.first?.timeFraction != 0, let latest = entries.last {
            entries.insert(H24TimeEntry(frameIndex: latest.frameIndex, timeFraction: 0), at: 0)
        }
        return entries
    }

    /// Use the authored solar coordinates for explicit phases and the solar curve for other times.
    private static func buildSolarEntries(
        frames: [RenderFramePlan],
        keyframesByID: [String: KeyframeSpec]
    ) -> [SolarEntry] {
        let ordered = frames.sorted { $0.time < $1.time }
        return ordered.map { frame in
            if frame.fromFrameID == frame.toFrameID,
               let kf = keyframesByID[frame.fromFrameID],
               let explicit = kf.solarPhase {
                let coords = explicit.solarCoordinates
                return SolarEntry(frameIndex: frame.index, altitude: coords.altitude, azimuth: coords.azimuth)
            }
            let coords = smoothSolarCoordinates(for: frame.time)
            return SolarEntry(frameIndex: frame.index, altitude: coords.altitude, azimuth: coords.azimuth)
        }
    }

    /// Smooth mid-latitude equinox solar curve:
    /// 00:00 -> (a=-32°, z=0°), 06:00 -> (a=0°, z=90°), 12:00 -> (a=+56°, z=180°), 18:00 -> (a=0°, z=270°).
    public static func smoothSolarCoordinates(for time: TimeOfDay) -> (altitude: Double, azimuth: Double) {
        let fraction = time.normalizedFraction // 0.0 at 00:00, 0.5 at 12:00
        let azimuth = (fraction * 360.0).truncatingRemainder(dividingBy: 360.0)
        // Cosine wave shifted so peak (+56°) occurs near 13:00 (solar noon) and trough (-32°) at 01:00
        let angle = (fraction - 0.54) * 2.0 * Double.pi
        let raw = cos(angle)
        let altitude = raw >= 0 ? (raw * 56.0) : (raw * 32.0)
        return (
            altitude: (altitude * 100).rounded() / 100.0,
            azimuth: (azimuth * 100).rounded() / 100.0
        )
    }

    /// Snap the closest free sampling slots to the authored keyframes, keeping the requested
    /// count. A uniform grid alone can miss entire scenes, including the selected covers.
    private static func lightingMinutes(keyframes: [KeyframeSpec], target: Int, night: TimeRange?) -> [Int] {
        let start = night?.end.minutesSinceMidnight ?? 0
        let duration = night.map { ($0.start.minutesSinceMidnight - start + 1440) % 1440 } ?? 1440
        let count = min(target, night == nil ? 1440 : duration + 1)
        let step = Double(duration) / Double(max(1, night == nil ? count : count - 1))
        var slots = (0..<count).map { Int((Double($0) * step).rounded()) }
        let required = Set(keyframes.map { ($0.time.minutesSinceMidnight - start + 1440) % 1440 })
        // Preserve the start of the active interval when there is room for a non-keyframe.
        var pinned = required
        if pinned.count < count { pinned.insert(0) }
        for minute in pinned.sorted() where !slots.contains(minute) {
            let free = slots.indices.filter { !pinned.contains(slots[$0]) }
            if let closest = free.min(by: { abs(slots[$0] - minute) < abs(slots[$1] - minute) }) {
                slots[closest] = minute
            }
        }
        return slots.map { ($0 + start) % 1440 }.sorted()
    }

    private static func closestIndex(to target: TimeOfDay, in times: [TimeOfDay]) -> Int {
        var bestIdx = 0
        var bestDist = Int.max
        let t = target.minutesSinceMidnight
        for (i, candidate) in times.enumerated() {
            let diff = abs(candidate.minutesSinceMidnight - t)
            let cyclic = min(diff, 1440 - diff)
            if cyclic < bestDist {
                bestDist = cyclic
                bestIdx = i
            }
        }
        return bestIdx
    }
}
