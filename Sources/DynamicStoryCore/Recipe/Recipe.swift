import Foundation

/// A 24-hour wall-clock time represented as `HH:MM` (00:00 ... 23:59).
public struct TimeOfDay: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) throws {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw RecipeError.invalidTimeFormat(String(format: "%02d:%02d", hour, minute))
        }
        self.hour = hour
        self.minute = minute
    }

    public init(parsing string: String) throws {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].count == 2, parts[1].count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else {
            throw RecipeError.invalidTimeFormat(string)
        }
        self.hour = h
        self.minute = m
    }

    public init(minutesSinceMidnight: Int) {
        let normalized = ((minutesSinceMidnight % 1440) + 1440) % 1440
        self.hour = normalized / 60
        self.minute = normalized % 60
    }

    public var minutesSinceMidnight: Int {
        hour * 60 + minute
    }

    /// Fraction of the 24-hour day in `[0.0, 1.0)`.
    public var normalizedFraction: Double {
        Double(minutesSinceMidnight) / 1440.0
    }

    public var formatted: String {
        String(format: "%02d:%02d", hour, minute)
    }

    public var description: String {
        formatted
    }

    public static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        try self.init(parsing: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(formatted)
    }
}

/// Time range supporting overnight spans such as `20:00` -> `08:00`.
public struct TimeRange: Sendable, Hashable, Codable {
    public var start: TimeOfDay
    public var end: TimeOfDay

    public init(start: TimeOfDay, end: TimeOfDay) {
        self.start = start
        self.end = end
    }

    /// Returns whether `time` falls inside `[start, end)` on a 24-hour clock.
    public func contains(_ time: TimeOfDay) -> Bool {
        let s = start.minutesSinceMidnight
        let e = end.minutesSinceMidnight
        let t = time.minutesSinceMidnight
        if s == e {
            return false
        } else if s < e {
            return t >= s && t < e
        } else {
            return t >= s || t < e
        }
    }
}

/// How macOS triggers frame transitions for the exported dynamic `.heic`.
public enum ScheduleDriver: String, Sendable, Hashable, Codable, CaseIterable {
    /// Fixed 24-hour wall-clock schedule (`apple_desktop:h24`).
    case time
    /// Local real sunrise/sunset solar position (`apple_desktop:solar`).
    case solar
}

/// Human-friendly solar stage presets mapped to macOS `apple_desktop:solar` altitude/azimuth angles.
public enum SolarPhase: String, Sendable, Hashable, Codable, CaseIterable {
    case dawn
    case sunrise
    case morning
    case noon
    case afternoon
    case sunset
    case dusk
    case night

    /// Standard solar altitude (degrees, -90...90) and azimuth (degrees, 0...360 clockwise from North).
    public var solarCoordinates: (altitude: Double, azimuth: Double) {
        switch self {
        case .dawn:      return (-4.0,  75.0)
        case .sunrise:   return ( 6.0,  92.0)
        case .morning:   return (28.0, 122.0)
        case .noon:      return (58.0, 180.0)
        case .afternoon: return (30.0, 238.0)
        case .sunset:    return ( 6.0, 268.0)
        case .dusk:      return (-6.0, 288.0)
        case .night:     return (-30.0, 0.0)
        }
    }

    /// Representative wall-clock time used for timeline sorting and preview scrubbing.
    public var defaultTime: TimeOfDay {
        switch self {
        case .dawn:      return try! TimeOfDay(hour: 5, minute: 30)
        case .sunrise:   return try! TimeOfDay(hour: 6, minute: 45)
        case .morning:   return try! TimeOfDay(hour: 9, minute: 30)
        case .noon:      return try! TimeOfDay(hour: 12, minute: 30)
        case .afternoon: return try! TimeOfDay(hour: 15, minute: 30)
        case .sunset:    return try! TimeOfDay(hour: 18, minute: 0)
        case .dusk:      return try! TimeOfDay(hour: 19, minute: 15)
        case .night:     return try! TimeOfDay(hour: 21, minute: 30)
        }
    }

    /// Infers a natural solar phase from a 24-hour timestamp when `solarPhase` is not explicitly set.
    public static func inferred(from time: TimeOfDay) -> SolarPhase {
        let m = time.minutesSinceMidnight
        switch m {
        case 300..<375:  return .dawn      // 05:00 - 06:14
        case 375..<480:  return .sunrise   // 06:15 - 07:59
        case 480..<690:  return .morning   // 08:00 - 11:29
        case 690..<870:  return .noon      // 11:30 - 14:29
        case 870..<1020: return .afternoon // 14:30 - 16:59
        case 1020..<1110: return .sunset   // 17:00 - 18:29
        case 1110..<1185: return .dusk     // 18:30 - 19:44
        default:         return .night     // 19:45 - 04:59
        }
    }
}

public struct ScheduleConfig: Sendable, Hashable, Codable {
    public var driver: ScheduleDriver?
    public var holdNightPlateau: Bool?
    public var nightRange: TimeRange
    public var targetFrameCount: Int
    public var lightAppearanceFrame: TimeOfDay
    public var darkAppearanceFrame: TimeOfDay

    public var effectiveDriver: ScheduleDriver {
        driver ?? .time
    }

    /// When true (default in lighting 24h mode), holds the night frame static during `nightRange` to save HEIC size.
    /// When false, lighting interpolation spans the full 24-hour cycle evenly.
    public var effectiveHoldNightPlateau: Bool {
        holdNightPlateau ?? true
    }

    public init(
        driver: ScheduleDriver? = .time,
        holdNightPlateau: Bool? = nil,
        nightRange: TimeRange,
        targetFrameCount: Int,
        lightAppearanceFrame: TimeOfDay,
        darkAppearanceFrame: TimeOfDay
    ) {
        self.driver = driver
        self.holdNightPlateau = holdNightPlateau
        self.nightRange = nightRange
        self.targetFrameCount = targetFrameCount
        self.lightAppearanceFrame = lightAppearanceFrame
        self.darkAppearanceFrame = darkAppearanceFrame
    }
}

public enum AnchorStrategy: String, Sendable, Hashable, Codable, CaseIterable {
    case anchor = "anchor"
    case anchorAndPrevious = "anchor_and_previous"
}

public enum ImageSizePreset: String, Sendable, Hashable, Codable, CaseIterable {
    case k1 = "1K"
    case k2 = "2K"
    case k4 = "4K"
}

public struct CanvasConfig: Sendable, Hashable, Codable {
    public var aspectRatio: String
    public var safeAreaPreset: String
    public var anchorStrategy: AnchorStrategy
    public var imageSize: ImageSizePreset?

    public init(
        aspectRatio: String = "16:9",
        safeAreaPreset: String = "macos-standard",
        anchorStrategy: AnchorStrategy = .anchorAndPrevious,
        imageSize: ImageSizePreset? = .k2
    ) {
        self.aspectRatio = aspectRatio
        self.safeAreaPreset = safeAreaPreset
        self.anchorStrategy = anchorStrategy
        self.imageSize = imageSize
    }
}

public struct StyleBible: Sendable, Hashable, Codable {
    public var artStyle: String
    public var lockedElements: [String]
    public var safeAreaRule: String
    public var characterGuide: String?
    public var sceneGuide: String?

    public init(
        artStyle: String,
        lockedElements: [String],
        safeAreaRule: String,
        characterGuide: String? = nil,
        sceneGuide: String? = nil
    ) {
        self.artStyle = artStyle
        self.lockedElements = lockedElements
        self.safeAreaRule = safeAreaRule
        self.characterGuide = characterGuide
        self.sceneGuide = sceneGuide
    }
}

public enum ReferenceStrategy: String, Sendable, Hashable, Codable, CaseIterable {
    case anchor = "anchor"
    case anchorAndPrevious = "anchor+prev"
}

public struct KeyframeSpec: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var time: TimeOfDay
    public var light: String
    public var action: String
    public var reference: ReferenceStrategy
    public var solarPhase: SolarPhase?
    public var promptOverride: String?

    public var effectiveSolarPhase: SolarPhase {
        solarPhase ?? SolarPhase.inferred(from: time)
    }

    public init(
        id: String,
        time: TimeOfDay,
        light: String,
        action: String,
        reference: ReferenceStrategy = .anchor,
        solarPhase: SolarPhase? = nil,
        promptOverride: String? = nil
    ) {
        self.id = id
        self.time = time
        self.light = light
        self.action = action
        self.reference = reference
        self.solarPhase = solarPhase
        self.promptOverride = promptOverride
    }
}

/// Optional user-supplied reference assets inside the project's `references/` directory.
public struct ReferenceAssetsConfig: Sendable, Hashable, Codable {
    /// Relative path inside the workspace, e.g. `references/anchor.png`.
    public var anchorImage: String?
    /// Optional character or style reference sheets, e.g. `references/cat_sheet.png`.
    public var characterSheets: [String]

    public init(anchorImage: String? = nil, characterSheets: [String] = []) {
        self.anchorImage = anchorImage
        self.characterSheets = characterSheets
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        anchorImage = try container.decodeIfPresent(String.self, forKey: .anchorImage)
        characterSheets = try container.decodeIfPresent([String].self, forKey: .characterSheets) ?? []
    }
}

public enum GeminiAPIStyle: String, Sendable, Hashable, Codable, CaseIterable {
    case interactions
    case generateContent
}

public struct ImageProviderConfig: Sendable, Hashable, Codable {
    public var kind: String
    public var model: String
    public var apiStyle: GeminiAPIStyle
    public var baseURL: String?

    private enum CodingKeys: String, CodingKey { case kind, model, apiStyle }

    public init(
        kind: String = "gemini",
        model: String = "gemini-nano-banana-2.1",
        apiStyle: GeminiAPIStyle = .interactions,
        baseURL: String? = nil
    ) {
        self.kind = kind
        self.model = model
        self.apiStyle = apiStyle
        self.baseURL = baseURL
    }
}

public struct StorytellerConfig: Sendable, Hashable, Codable {
    public var baseURL: String = ""
    public var model: String

    private enum CodingKeys: String, CodingKey { case model }

    public init(
        baseURL: String = "https://generativelanguage.googleapis.com/v1beta/openai",
        model: String = "gemini-4-hydrogen"
    ) {
        self.baseURL = baseURL
        self.model = model
    }
}

/// Legacy v1 settings. Service configuration lives outside recipes.
public struct ProviderSettings: Sendable, Hashable, Codable {
    public var imageProvider: ImageProviderConfig
    public var storyteller: StorytellerConfig?

    public init(
        imageProvider: ImageProviderConfig = ImageProviderConfig(),
        storyteller: StorytellerConfig? = nil
    ) {
        self.imageProvider = imageProvider
        self.storyteller = storyteller
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        imageProvider = try container.decodeIfPresent(ImageProviderConfig.self, forKey: .imageProvider)
            ?? ImageProviderConfig()
        storyteller = try container.decodeIfPresent(StorytellerConfig.self, forKey: .storyteller)
    }
}

/// Canonical `project.json` recipe schema (v1).
public struct Recipe: Sendable, Hashable, Codable {
    public var schemaVersion: Int
    public var title: String
    public var mode: WallpaperMode
    public var schedule: ScheduleConfig
    public var canvas: CanvasConfig
    public var styleBible: StyleBible
    public var references: ReferenceAssetsConfig?
    /// Legacy model preferences only. Base URLs are excluded from both v1 codecs.
    public var providers: ProviderSettings?
    public var keyframes: [KeyframeSpec]

    public init(
        schemaVersion: Int = DynamicStoryCore.supportedRecipeSchemaVersion,
        title: String,
        mode: WallpaperMode,
        schedule: ScheduleConfig,
        canvas: CanvasConfig = CanvasConfig(),
        styleBible: StyleBible,
        references: ReferenceAssetsConfig? = nil,
        providers: ProviderSettings? = nil,
        keyframes: [KeyframeSpec]
    ) {
        self.schemaVersion = schemaVersion
        self.title = title
        self.mode = mode
        self.schedule = schedule
        self.canvas = canvas
        self.styleBible = styleBible
        self.references = references
        self.providers = providers
        self.keyframes = keyframes
    }

    /// Only creative content belongs in a community copy.
    public func exportSanitized() -> Recipe {
        var copy = self
        copy.references = nil
        copy.providers = nil
        return copy
    }

    /// Generates a ready-to-edit starter template for `dsw init` and the SwiftUI app.
    public static func defaultTemplate(title: String, mode: WallpaperMode) -> Recipe {
        let nightStart = try! TimeOfDay(hour: 20, minute: 0)
        let nightEnd = try! TimeOfDay(hour: 8, minute: 0)
        let lightTime = try! TimeOfDay(hour: 13, minute: 30)
        let darkTime = try! TimeOfDay(hour: 20, minute: 0)

        switch mode {
        case .lighting:
            let frames = [
                KeyframeSpec(id: "k01_morning", time: try! TimeOfDay(hour: 10, minute: 0), light: "清晨斜射暖光，空气通透微带晨雾", action: "固定构图与镜头，清晨光线柔和照亮场景", reference: .anchor),
                KeyframeSpec(id: "k02_day", time: try! TimeOfDay(hour: 13, minute: 30), light: "正午明朗自然日光，阴影清晰短促", action: "固定构图与镜头，明亮白昼主光状态", reference: .anchor),
                KeyframeSpec(id: "k03_evening", time: try! TimeOfDay(hour: 17, minute: 30), light: "黄昏琥珀金色余晖，拉长暖色投影", action: "固定构图与镜头，夕阳暖光照映轮廓", reference: .anchor),
                KeyframeSpec(id: "k04_night", time: try! TimeOfDay(hour: 20, minute: 0), light: "静谧深蓝月夜，室内或远处透出微弱暖灯", action: "固定构图与镜头，宁静夜晚氛围", reference: .anchor),
            ]
            return Recipe(
                title: title,
                mode: .lighting,
                schedule: ScheduleConfig(
                    nightRange: TimeRange(start: nightStart, end: nightEnd),
                    targetFrameCount: 24,
                    lightAppearanceFrame: lightTime,
                    darkAppearanceFrame: darkTime
                ),
                canvas: CanvasConfig(aspectRatio: "16:9", safeAreaPreset: "macos-standard", anchorStrategy: .anchor, imageSize: .k2),
                styleBible: StyleBible(
                    artStyle: "细腻电影感插画，高清晰度自然光影层次，无文字无水印",
                    lockedElements: ["相机机位与焦段完全锁定", "建筑、地平线与所有静态物体像素级对齐", "仅允许光线色温与阴影方向随时间变化"],
                    safeAreaRule: "主体构图位于画面中央 60% 安全区域，顶部 10% 与底部 12% 保持干净留白以避开 macOS 菜单栏与 Dock"
                ),
                keyframes: frames
            )

        case .comic:
            let frames = [
                KeyframeSpec(id: "k01", time: try! TimeOfDay(hour: 8, minute: 0), light: "清晨斜射暖光", action: "橘猫在木质窗台上伸懒腰打哈欠，窗外微风轻拂", reference: .anchor),
                KeyframeSpec(id: "k02", time: try! TimeOfDay(hour: 10, minute: 0), light: "明亮上午阳光", action: "橘猫趴在阳光光斑里专注舔毛", reference: .anchorAndPrevious),
                KeyframeSpec(id: "k03", time: try! TimeOfDay(hour: 12, minute: 0), light: "正午明亮日光", action: "橘猫蹲在窗边盯着窗外飞过的小鸟，尾巴轻摆", reference: .anchorAndPrevious),
                KeyframeSpec(id: "k04", time: try! TimeOfDay(hour: 13, minute: 30), light: "温暖午后阳光", action: "橘猫蜷在窗台抱枕旁眯眼打盹", reference: .anchorAndPrevious),
                KeyframeSpec(id: "k05", time: try! TimeOfDay(hour: 15, minute: 30), light: "柔和下午斜阳", action: "橘猫醒来轻拍窗台上的小盆栽叶片", reference: .anchorAndPrevious),
                KeyframeSpec(id: "k06", time: try! TimeOfDay(hour: 17, minute: 30), light: "黄昏橘红色落日余晖", action: "橘猫端坐窗前静静望着金色晚霞", reference: .anchorAndPrevious),
                KeyframeSpec(id: "k07", time: try! TimeOfDay(hour: 19, minute: 0), light: "蓝调暮色与室内暖黄台灯亮起", action: "书桌小台灯亮起，橘猫趴在窗台看远处亮灯的街道", reference: .anchorAndPrevious),
                KeyframeSpec(id: "k08", time: try! TimeOfDay(hour: 20, minute: 0), light: "静谧月夜与柔和暖光夜灯", action: "夜色深沉，橘猫在温暖抱枕上安稳熟睡", reference: .anchorAndPrevious),
            ]
            return Recipe(
                title: title,
                mode: .comic,
                schedule: ScheduleConfig(
                    nightRange: TimeRange(start: nightStart, end: nightEnd),
                    targetFrameCount: frames.count,
                    lightAppearanceFrame: lightTime,
                    darkAppearanceFrame: darkTime
                ),
                canvas: CanvasConfig(aspectRatio: "16:9", safeAreaPreset: "macos-standard", anchorStrategy: .anchorAndPrevious, imageSize: .k2),
                styleBible: StyleBible(
                    artStyle: "温暖日系水彩插画，细腻纸张纹理，柔和轮廓线，无文字无对话框",
                    lockedElements: ["木质窗框与室内固定机位透视保持一致", "橘猫毛色花纹与体型特征保持一致", "窗台绿植与抱枕位置固定"],
                    safeAreaRule: "主体角色与核心道具位于画面中央偏下 60% 安全区域，顶部 10% 与底部 12% 留白以避开 macOS 菜单栏与 Dock，左右各留 6% 兼顾 16:10 裁切"
                ),
                keyframes: frames
            )
        }
    }
}

public enum RecipeError: Error, LocalizedError, Sendable {
    case invalidTimeFormat(String)

    public var errorDescription: String? {
        switch self {
        case .invalidTimeFormat(let raw):
            return "Invalid time format '\(raw)'. Expected 24-hour HH:MM (00:00 to 23:59)."
        }
    }
}
