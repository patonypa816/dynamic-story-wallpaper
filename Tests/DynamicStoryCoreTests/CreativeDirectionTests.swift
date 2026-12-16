import Foundation
import Testing
@testable import DynamicStoryCore

@Suite("Creative directions and storyboards")
struct CreativeDirectionTests {
    private static let idea = "一只橘猫在雨天书店度过的一天"
    private static let directions = [
        CreativeDirection(
            title: "窗边的雨",
            summary: "橘猫在窗台看着雨线从清晨拖到夜里。",
            artStyle: "带纸纹的暖色水彩",
            characterGuide: "橘猫有白色前爪和一只折耳",
            sceneGuide: "固定机位面对橡木窗框，窗左侧为绿色台灯"
        ),
        CreativeDirection(
            title: "楼梯上的书页",
            summary: "橘猫跟着翻开的书页从柜台走到阁楼。",
            artStyle: "蓝白双色木刻版画",
            characterGuide: "盘着粗短的橘色条纹尾巴",
            sceneGuide: "侧视阁楼楼梯，梯下堆着牛皮纸包书"
        ),
        CreativeDirection(
            title: "打烊铃",
            summary: "店里几次响铃，橘猫最终在店门锁好时入睡。",
            artStyle: "高对比拼贴画",
            characterGuide: "圆脸橘猫佩戴银色小铃铛",
            sceneGuide: "从店内正对玻璃门，雨伞架在右侧"
        ),
    ]

    @Test("Directions come from one text request with the original brief and language instruction")
    func generatesThreeDirections() async throws {
        let output = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.directions))
        let transport = try StorytellerTestTransport(content: ["directions": output], fenced: true)
        let results = try await storyteller(transport).generateDirections(StoryboardRequest(idea: Self.idea, mode: .comic))

        #expect(results == Self.directions)
        let requests = await transport.requests
        #expect(requests.count == 1)
        let messages = try chatMessages(in: #require(requests.first))
        let system = try #require(messages.first?["content"])
        let user = try #require(messages.last?["content"])
        #expect(system.contains("language of the user's idea"))
        #expect(system.contains("comic mode"))
        #expect(system.contains("exactly three"))
        #expect(user.contains(Self.idea))
    }

    @Test("Direction results reject invalid counts, normalized duplicates, missing fields, and empty prose", arguments: [
        "count", "duplicate title", "duplicate summary", "missing", "blank", "wrong type",
    ])
    func invalidDirections(_ problem: String) async throws {
        let data = try JSONEncoder().encode(Self.directions)
        var output = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        switch problem {
        case "count": output.removeLast()
        case "duplicate title": output[1]["title"] = " 窗边的雨。\n"
        case "duplicate summary": output[1]["summary"] = Self.directions[0].summary
        case "missing": output[1].removeValue(forKey: "sceneGuide")
        case "blank": output[1]["characterGuide"] = " \n。 "
        case "wrong type": output[1]["artStyle"] = 3
        default: Issue.record("Unknown invalid direction test fixture")
        }
        let transport = try StorytellerTestTransport(content: ["directions": output])
        await #expect(throws: ProviderError.self) {
            try await storyteller(transport).generateDirections(StoryboardRequest(idea: Self.idea, mode: .comic))
        }
    }

    @Test("A selected direction governs sorted frames, local settings, and every drawing prompt")
    func draftAndDrawingPrompts() async throws {
        let transport = try StorytellerTestTransport(content: storyboardOutput())
        let direction = Self.directions[0]
        let nightStart = try TimeOfDay(hour: 21, minute: 0)
        let draft = try await storyteller(transport).generateRecipeDraft(StoryboardRequest(
            idea: Self.idea, mode: .comic, frameCount: 2, nightStart: nightStart, direction: direction
        ))

        #expect(draft.title == "书店雨景")
        #expect(draft.mode == .comic)
        #expect(draft.schedule.targetFrameCount == 2)
        #expect(draft.schedule.nightRange.start == nightStart)
        #expect(draft.canvas.aspectRatio == "16:9")
        #expect(draft.canvas.safeAreaPreset == "macos-standard")
        #expect(draft.keyframes.map(\.id) == ["k01", "k02"])
        #expect(draft.keyframes.map(\.reference) == [.anchor, .anchorAndPrevious])
        #expect(draft.keyframes.allSatisfy { $0.promptOverride == nil })
        #expect(draft.providers == nil)
        #expect(draft.references == nil)
        #expect(draft.styleBible.artStyle == direction.artStyle)
        #expect(draft.styleBible.characterGuide == direction.characterGuide)
        #expect(draft.styleBible.sceneGuide == direction.sceneGuide)

        let requests = await transport.requests
        let messages = try chatMessages(in: #require(requests.first))
        let system = try #require(messages.first?["content"])
        let user = try #require(messages.last?["content"])
        #expect(system.contains("exactly 2"))
        #expect(system.contains("16:9"))
        #expect(system.contains("16:10 crop"))
        for text in [Self.idea, direction.summary, direction.artStyle, direction.characterGuide, direction.sceneGuide] {
            #expect(user.contains(text))
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsw-creative-direction-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = try ProjectWorkspace.initialize(at: directory, title: "Creative directions", mode: .comic)
        try workspace.saveRecipe(draft)
        #expect(try workspace.loadRecipe() == draft)

        let imageProvider = CreativePromptRecorder()
        let anchor = try await GenerationOrchestrator.generate(workspace: workspace, provider: imageProvider, anchorOnly: true)
        let batch = try await GenerationOrchestrator.generate(workspace: workspace, provider: imageProvider)
        let rework = try await GenerationOrchestrator.generate(
            workspace: workspace, provider: imageProvider, targetFrameID: "k02", redrawInstruction: "修正猫的白爪"
        )
        #expect(anchor.map(\.frameID) == ["k01"])
        #expect(batch.map(\.frameID) == ["k02"])
        #expect(rework.first?.archivedPreviousPath != nil)
        let prompts = await imageProvider.prompts
        #expect(prompts.count == 3)
        #expect(prompts.last?.contains("修正猫的白爪") == true)
        #expect(prompts.dropLast().allSatisfy { !$0.contains("修正猫的白爪") })
        #expect(try workspace.loadRecipe() == draft)
        for prompt in prompts {
            #expect(prompt.contains(direction.artStyle))
            #expect(prompt.contains(direction.characterGuide))
            #expect(prompt.contains(direction.sceneGuide))
            #expect(prompt.contains("16:10 crop"))
        }
    }

    @Test("Changing the storyboard or missing scenes after approval sends no image request")
    func staleDrawingReview() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ws = try ProjectWorkspace.initialize(at: directory, title: "Review scope", mode: .comic)
        let original = try ws.loadRecipe()
        let ids = original.keyframes.map(\.id)
        let recorder = CreativePromptRecorder()
        await #expect(throws: ProviderError.self) {
            try await GenerationOrchestrator.generate(workspace: ws, provider: recorder,
                                                      approvedFrameIDs: Array(ids.dropFirst()), approvedRecipe: original)
        }
        var updated = original
        updated.keyframes[0].action = "An unexpected change"
        try ws.saveRecipe(updated)
        await #expect(throws: ProviderError.self) {
            try await GenerationOrchestrator.generate(workspace: ws, provider: recorder,
                                                      approvedFrameIDs: ids, approvedRecipe: original)
        }
        #expect(await recorder.prompts.isEmpty)
        #expect(ws.resolveAnchorFrameID(for: updated) == nil)
    }

    @Test("A draft rejects a wrong mode or count, invalid IDs or times, and missing fields", arguments: [
        "mode", "count", "ID", "duplicate ID", "time", "duplicate time", "missing light",
    ])
    func invalidDraft(_ problem: String) async throws {
        var output = storyboardOutput()
        var frames = try #require(output["keyframes"] as? [[String: String]])
        switch problem {
        case "mode": output["mode"] = "lighting"
        case "count": frames.removeLast()
        case "ID": frames[1]["id"] = "../path"
        case "duplicate ID": frames[1]["id"] = "K02"
        case "time": frames[1]["time"] = "26:38"
        case "duplicate time": frames[1]["time"] = frames[0]["time"]
        case "missing light": frames[1].removeValue(forKey: "light")
        default: Issue.record("Unknown invalid storyboard test fixture")
        }
        output["keyframes"] = frames
        let transport = try StorytellerTestTransport(content: output)
        await #expect(throws: ProviderError.self) {
            try await storyteller(transport).generateRecipeDraft(StoryboardRequest(
                idea: Self.idea, mode: .comic, frameCount: 2, direction: Self.directions[0]
            ))
        }
    }

    @Test("Lighting drafts use the requested keyframe count and anchor-only references")
    func lightingDraft() async throws {
        var output = storyboardOutput()
        output["mode"] = "lighting"
        let transport = try StorytellerTestTransport(content: output)
        let draft = try await storyteller(transport).generateRecipeDraft(StoryboardRequest(
            idea: Self.idea, mode: .lighting, frameCount: 2, direction: Self.directions[0]
        ))
        #expect(draft.keyframes.count == 2)
        #expect(draft.schedule.targetFrameCount == 24)
        #expect(draft.canvas.anchorStrategy == .anchor)
        #expect(draft.keyframes.allSatisfy { $0.reference == .anchor })
    }

    @Test("The one-step draft accepts an omitted count and keeps valid legacy reference strategies")
    func legacyDraft() async throws {
        let transport = try StorytellerTestTransport(content: storyboardOutput())
        let draft = try await storyteller(transport).generateRecipeDraft(StoryboardRequest(idea: Self.idea, mode: .comic))
        #expect(draft.keyframes.count == 2)
        #expect(draft.keyframes.map(\.reference) == [.anchorAndPrevious, .anchor])
    }

    @Test("An old StyleBible still decodes and a local prompt override retains priority")
    func oldStyleBibleAndManualOverride() throws {
        let legacyStyle = Data(#"{"artStyle":"Watercolor","lockedElements":[],"safeAreaRule":"Clear edges"}"#.utf8)
        let style = try JSONDecoder().decode(StyleBible.self, from: legacyStyle)
        #expect(style.characterGuide == nil)
        #expect(style.sceneGuide == nil)

        var recipe = Recipe.defaultTemplate(title: "Local override", mode: .comic)
        recipe.styleBible.characterGuide = Self.directions[0].characterGuide
        recipe.styleBible.sceneGuide = Self.directions[0].sceneGuide
        var frame = try #require(recipe.keyframes.first)
        frame.promptOverride = "  Local custom prompt\n"
        #expect(PromptComposer.compose(recipe: recipe, keyframe: frame, isAnchor: false) == "Local custom prompt")
    }

    private func storyteller(_ transport: StorytellerTestTransport) -> OpenAICompatibleStoryteller {
        OpenAICompatibleStoryteller(apiKey: "mock-key", baseURL: "https://example.invalid/v1", transport: transport)
    }

    private func chatMessages(in request: URLRequest) throws -> [[String: String]] {
        let body = try #require(request.httpBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try #require(payload["messages"] as? [[String: String]])
    }

    private func storyboardOutput() -> [String: Any] {
        [
            "schemaVersion": 1,
            "title": "书店雨景",
            "mode": "comic",
            "canvas": ["aspectRatio": "1:1"],
            "references": ["anchorImage": "../external.png"],
            "providers": ["imageProvider": ["baseURL": "https://example.invalid/override", "apiKey": "invented"]],
            "styleBible": [
                "artStyle": "模型另选的风格", "lockedElements": ["窗台"], "safeAreaRule": "窗框顶部留空",
                "characterGuide": "模型另选的角色", "sceneGuide": "模型另选的场景",
            ] as [String: Any],
            "keyframes": [
                ["id": "k02", "time": "22:00", "light": "台灯亮起", "action": "橘猫睡着", "reference": "anchor", "promptOverride": "外部提示词"],
                ["id": "k01", "time": "09:00", "light": "阴天漫射光", "action": "橘猫望向窗外", "reference": "anchor+prev"],
            ],
        ]
    }
}

private actor StorytellerTestTransport: HTTPTransport {
    private let body: Data
    private(set) var requests: [URLRequest] = []

    init(content: [String: Any], fenced: Bool = false) throws {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: content), as: UTF8.self)
        let text = fenced ? "```json\n\(json)\n```" : json
        body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": text]]]])
    }

    func send(_ request: URLRequest) async throws -> HTTPResponseData {
        requests.append(request)
        return HTTPResponseData(statusCode: 200, body: body)
    }
}

private actor CreativePromptRecorder: ImageEditProvider {
    let identifier = "creative-prompt-recorder"
    private(set) var prompts: [String] = []

    func generateAnchor(_ request: AnchorGenerationRequest) async throws -> GeneratedImage {
        try record(request.prompt)
    }

    func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage {
        try record(request.prompt)
    }

    private func record(_ prompt: String) throws -> GeneratedImage {
        prompts.append(prompt)
        return GeneratedImage(data: try generationTestPNG(), mimeType: "image/png")
    }
}
