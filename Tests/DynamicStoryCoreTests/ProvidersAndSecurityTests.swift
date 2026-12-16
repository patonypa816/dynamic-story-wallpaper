import Foundation
import Testing
@testable import DynamicStoryCore

private final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var captured: [URLRequest] = []
    private let handler: @Sendable (URLRequest) throws -> HTTPResponseData

    init(handler: @escaping @Sendable (URLRequest) throws -> HTTPResponseData) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.withLock { captured }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponseData {
        lock.withLock { captured.append(request) }
        return try handler(request)
    }
}

@Test("CredentialResolver prioritizes environment over store and redacts secrets")
func credentialResolutionAndRedaction() throws {
    let mem = InMemoryCredentialStore(initial: [.gemini: "kc-secret-12345"])

    let fromStore = CredentialResolver(store: mem, environment: [:])
    #expect(try fromStore.resolve(for: .gemini) == "kc-secret-12345")
    #expect(fromStore.status(for: .gemini).source == .keychain)
    #expect(fromStore.status(for: .gemini).configured)

    let fromEnv = CredentialResolver(store: mem, environment: ["GEMINI_API_KEY": "env-secret-99999"])
    #expect(try fromEnv.resolve(for: .gemini) == "env-secret-99999")
    #expect(fromEnv.status(for: .gemini).source == .environment)

    let redacted = SecretRedactor.redact("Auth failed for key env-secret-99999", secrets: ["env-secret-99999"])
    #expect(!redacted.contains("env-secret-99999"))
    #expect(redacted.contains("[REDACTED]"))
}

@Test("GeminiImageProvider sends Interactions API payload and parses image response")
func geminiInteractionsPayloadAndParsing() async throws {
    let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let respJSON: [String: Any] = [
        "id": "int_001",
        "status": "completed",
        "steps": [
            [
                "type": "model_output",
                "content": [
                    ["type": "image", "mime_type": "image/png", "data": fakePNG.base64EncodedString()]
                ],
            ]
        ],
    ]
    let respData = try JSONSerialization.data(withJSONObject: respJSON)
    let transport = MockHTTPTransport { _ in
        HTTPResponseData(statusCode: 200, body: respData)
    }

    let provider = GeminiImageProvider(
        apiKey: "test-gemini-key",
        model: "gemini-nano-banana-2.1",
        apiStyle: .interactions,
        transport: transport
    )
    let result = try await provider.generateAnchor(AnchorGenerationRequest(
        prompt: "A serene mountain sunrise",
        aspectRatio: "16:9",
        imageSize: .k2
    ))

    #expect(result.data == fakePNG)
    #expect(result.preferredFileExtension == "png")

    let req = try #require(transport.requests.first)
    #expect(req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions")
    #expect(req.value(forHTTPHeaderField: "Api-Revision") == "2026-05-20")
    #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "test-gemini-key")

    let bodyData = try #require(req.httpBody)
    let bodyObj = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
    #expect(bodyObj["model"] as? String == "gemini-nano-banana-2.1")
    let responseFormat = try #require(bodyObj["response_format"] as? [String: Any])
    #expect(responseFormat["aspect_ratio"] as? String == "16:9")
    #expect(responseFormat["image_size"] as? String == "2K")
}

@Test("GeminiImageProvider supports generateContent compatibility mode and redacts errors")
func geminiGenerateContentAndRedaction() async throws {
    let fakePNG = Data([0x89, 0x50, 0x4E, 0x47])
    let okJSON: [String: Any] = [
        "candidates": [
            [
                "content": [
                    "parts": [
                        ["inlineData": ["mimeType": "image/png", "data": fakePNG.base64EncodedString()]]
                    ]
                ]
            ]
        ]
    ]
    let okData = try JSONSerialization.data(withJSONObject: okJSON)
    let transport = MockHTTPTransport { _ in
        HTTPResponseData(statusCode: 200, body: okData)
    }

    let provider = GeminiImageProvider(
        apiKey: "super-secret-key-xyz",
        model: "gemini-3-pro-image",
        apiStyle: .generateContent,
        transport: transport
    )
    let anchor = ReferenceImageInput(data: fakePNG, mimeType: "image/png", label: "anchor")
    let out = try await provider.editFrame(FrameEditRequest(
        prompt: "Shift lighting to sunset",
        aspectRatio: "16:9",
        imageSize: .k4,
        anchorImage: anchor
    ))
    #expect(out.data == fakePNG)
    let req = try #require(transport.requests.first)
    #expect(req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3-pro-image:generateContent")

    // Verify API key is redacted from HTTP error messages
    let failTransport = MockHTTPTransport { _ in
        HTTPResponseData(statusCode: 403, body: Data("Invalid key super-secret-key-xyz".utf8))
    }
    let failProvider = GeminiImageProvider(
        apiKey: "super-secret-key-xyz",
        apiStyle: .interactions,
        transport: failTransport
    )
    do {
        _ = try await failProvider.generateAnchor(AnchorGenerationRequest(prompt: "test"))
        Issue.record("Expected HTTP 403 error")
    } catch {
        #expect(!error.localizedDescription.contains("super-secret-key-xyz"))
        #expect(error.localizedDescription.contains("[REDACTED]"))
    }
}

@Test("GenerationOrchestrator supports anchor-only and single-frame rework with history archiving")
func generationOrchestratorWorkflow() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("dsw-gen-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let ws = try ProjectWorkspace.initialize(at: tempDir, title: "Orch Test", mode: .comic)
    let png = try generationTestPNG()
    let respJSON: [String: Any] = [
        "steps": [[
            "type": "model_output",
            "content": [["type": "image", "mime_type": "image/png", "data": png.base64EncodedString()]]
        ]]
    ]
    let respData = try JSONSerialization.data(withJSONObject: respJSON)
    let transport = MockHTTPTransport { _ in HTTPResponseData(statusCode: 200, body: respData) }
    let provider = GeminiImageProvider(apiKey: "test-key", transport: transport)

    // Gate 2: generate anchor only
    let anchorRecords = try await GenerationOrchestrator.generate(
        workspace: ws,
        provider: provider,
        anchorOnly: true
    )
    #expect(anchorRecords.count == 1)
    #expect(anchorRecords[0].frameID == "k01")
    #expect(anchorRecords[0].mode == "anchor")

    let approvedAnchor = try await GenerationOrchestrator.generate(workspace: ws, provider: provider, anchorOnly: true)
    #expect(approvedAnchor.isEmpty)

    // Rework single frame k01 -> previous version archived
    let reworkRecords = try await GenerationOrchestrator.generate(
        workspace: ws,
        provider: provider,
        targetFrameID: "k01"
    )
    #expect(reworkRecords.count == 1)
    #expect(reworkRecords[0].archivedPreviousPath != nil)
    #expect(try ws.listHistory(for: "k01").count == 1)

    // The default batch fills only the seven missing frames.
    let remainingRecords = try await GenerationOrchestrator.generate(
        workspace: ws,
        provider: provider
    )
    #expect(remainingRecords.count == 7)
    #expect(!remainingRecords.contains(where: { $0.frameID == "k01" }))
    #expect(try ws.listHistory(for: "k01").count == 1)
}

@Test("OpenAICompatibleStoryteller parses fenced JSON into valid Recipe")
func storytellerParsesFencedJSON() async throws {
    let sampleRecipe = Recipe.defaultTemplate(title: "Rainy Bookstore Cat", mode: .comic)
    let encoder = JSONEncoder()
    let recipeJSON = String(data: try encoder.encode(sampleRecipe), encoding: .utf8)!
    let wrappedContent = "```json\n\(recipeJSON)\n```"
    let chatResp: [String: Any] = [
        "choices": [
            ["message": ["role": "assistant", "content": wrappedContent]]
        ]
    ]
    let chatData = try JSONSerialization.data(withJSONObject: chatResp)
    let transport = MockHTTPTransport { _ in HTTPResponseData(statusCode: 200, body: chatData) }

    let storyteller = OpenAICompatibleStoryteller(
        apiKey: "llm-key",
        baseURL: "https://example.com/v1",
        model: "gemini-4-hydrogen",
        transport: transport
    )
    let draft = try await storyteller.generateRecipeDraft(StoryboardRequest(idea: "Rainy bookstore cat", mode: .comic))
    #expect(draft.title == "Rainy Bookstore Cat")
    #expect(RecipeValidator.validate(draft).isValid)
}

@Test("CredentialValidator verifies Gemini/OpenAI keys without leaking secrets")
func credentialValidatorChecks() async throws {
    let okTransport = MockHTTPTransport { req in
        #expect(req.httpMethod == "GET")
        #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "valid-key-abc")
        return HTTPResponseData(statusCode: 200, body: Data("{\"models\":[]}".utf8))
    }
    let okResult = await CredentialValidator.verify(account: .gemini, apiKey: "valid-key-abc", transport: okTransport)
    #expect(okResult.state == .valid)
    #expect(okResult.httpStatusCode == 200)

    let badTransport = MockHTTPTransport { _ in
        HTTPResponseData(statusCode: 403, body: Data("API key bad-key-secret is invalid".utf8))
    }
    let badResult = await CredentialValidator.verify(account: .gemini, apiKey: "bad-key-secret", transport: badTransport)
    #expect(badResult.state == .invalid)
    #expect(badResult.httpStatusCode == 403)
    #expect(!badResult.message.contains("bad-key-secret"))
}

@Test("OpenAIImageProvider generates and edits via OpenAI-compatible endpoints")
func openAIImageProviderRoundTrip() async throws {
    let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0A])
    let respJSON: [String: Any] = [
        "data": [
            ["b64_json": fakePNG.base64EncodedString()]
        ]
    ]
    let respData = try JSONSerialization.data(withJSONObject: respJSON)
    let transport = MockHTTPTransport { req in
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer test-openai-key")
        return HTTPResponseData(statusCode: 200, body: respData)
    }

    let provider = OpenAIImageProvider(
        identifier: "custom",
        apiKey: "test-openai-key",
        model: "gpt-image-1",
        baseURL: "https://proxy.example.com/v1",
        transport: transport
    )
    let anchor = try await provider.generateAnchor(AnchorGenerationRequest(prompt: "Sunny cat window"))
    #expect(anchor.data == fakePNG)
    #expect(transport.requests.first?.url?.absoluteString == "https://proxy.example.com/v1/images/generations")

    let edited = try await provider.editFrame(FrameEditRequest(
        prompt: "Evening lighting",
        anchorImage: ReferenceImageInput(data: fakePNG, mimeType: "image/png", label: "anchor")
    ))
    #expect(edited.data == fakePNG)
    #expect(transport.requests.last?.url?.absoluteString == "https://proxy.example.com/v1/images/edits")
}

@Test("OpenAI uses the documented wallpaper size on the default model and preserves unknown gateway sizes")
func openAIImageRequestSizes() async throws {
    let response = try mockRevisionResponse(api: "openai", image: Data("offline image".utf8))
    let transport = MockHTTPTransport { req in
        let body = try #require(req.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let model = try #require(json["model"] as? String)
        #expect(json["size"] as? String == (model == "gpt-image-2" ? "1536x864" : "1536x1024"))
        #expect(json["response_format"] == nil)
        return HTTPResponseData(statusCode: 200, body: response)
    }
    let modern = OpenAIImageProvider(apiKey: "offline-test", transport: transport)
    let custom = OpenAIImageProvider(apiKey: "offline-test", model: "other-gateway-model", transport: transport)
    _ = try await modern.generateAnchor(AnchorGenerationRequest(prompt: "A sunny window"))
    _ = try await custom.generateAnchor(AnchorGenerationRequest(prompt: "A sunny window"))
    #expect(transport.requests.count == 2)
}

@Test("An OpenAI-compatible CDN download has no API key and its signed URL stays out of errors")
func openAICDNDownloadRedaction() async throws {
    let response = Data(#"{"data":[{"url":"https://cdn.example.com/image.png?sig=private-signature"}]}"#.utf8)
    let transport = MockHTTPTransport { request in
        if request.url?.host == "cdn.example.com" {
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.httpBody == nil)
            let url = try #require(request.url)
            throw URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: url])
        }
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer offline-test")
        return HTTPResponseData(statusCode: 200, body: response)
    }
    let provider = OpenAIImageProvider(apiKey: "offline-test", transport: transport)
    do {
        _ = try await provider.generateAnchor(AnchorGenerationRequest(prompt: "A sunny window"))
        Issue.record("Expected the mock CDN download to fail")
    } catch {
        #expect(!error.localizedDescription.contains("private-signature"))
    }
    #expect(transport.requests.count == 2)
}

@Test("Image provider error truncation cannot expose a key prefix", arguments: ["openai", "gemini"])
func imageErrorRedactsBeforeTruncating(api: String) async throws {
    let apiKey = "sensitive-key-with-a-long-suffix"
    let limit = api == "openai" ? 500 : 600
    let body = Data((String(repeating: ".", count: limit - 13) + apiKey).utf8)
    let transport = MockHTTPTransport { _ in HTTPResponseData(statusCode: 403, body: body) }
    let provider: any ImageEditProvider = api == "openai"
        ? OpenAIImageProvider(apiKey: apiKey, transport: transport)
        : GeminiImageProvider(apiKey: apiKey, transport: transport)
    do {
        _ = try await provider.generateAnchor(AnchorGenerationRequest(prompt: "A sunny window"))
        Issue.record("Expected HTTP 403 error")
    } catch {
        #expect(!error.localizedDescription.contains("sensitive-key"))
        #expect(error.localizedDescription.contains("[REDACTED]"))
    }
}

@Test("CredentialValidator discovers and ranks available models from Gemini and OpenAI endpoints")
func credentialValidatorParsesAvailableModels() async throws {
    let geminiJSON: [String: Any] = [
        "models": [
            ["name": "models/text-embedding-004", "displayName": "Text Embedding"],
            ["name": "models/gemini-2.5-flash", "displayName": "Gemini 2.5 Flash"],
            ["name": "models/gemini-nano-banana-2.1", "displayName": "Nano Banana 2.1"],
        ]
    ]
    let geminiBody = try JSONSerialization.data(withJSONObject: geminiJSON)
    let geminiTransport = MockHTTPTransport { _ in
        HTTPResponseData(statusCode: 200, body: geminiBody)
    }
    let geminiRes = await CredentialValidator.verify(account: .gemini, apiKey: "test-key", transport: geminiTransport)
    #expect(geminiRes.state == .valid)
    #expect(geminiRes.availableModels.count == 2)
    #expect(geminiRes.availableModels.first?.id == "gemini-nano-banana-2.1")
    #expect(geminiRes.availableModels.first?.isImageCapable == true)

    let openaiJSON: [String: Any] = [
        "data": [
            ["id": "text-embedding-3-large"],
            ["id": "dall-e-3"],
            ["id": "gpt-4o"],
            ["id": "models/gemini-4-hydrogen"],
        ]
    ]
    let openaiBody = try JSONSerialization.data(withJSONObject: openaiJSON)
    let openaiTransport = MockHTTPTransport { _ in
        HTTPResponseData(statusCode: 200, body: openaiBody)
    }
    let storyRes = await CredentialValidator.verify(account: .storyteller, apiKey: "test-key", transport: openaiTransport)
    #expect(storyRes.state == .valid)
    #expect(storyRes.availableModels.map(\.id) == ["gemini-4-hydrogen", "gpt-4o"])
}

@Test("GenerationOrchestrator retains the first non-k01 anchor through failed batches and single-frame rework")
func orchestratorAllowsAnyFrameFirstAsAnchor() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-any-first-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }

    let ws = try ProjectWorkspace.initialize(at: dir, title: "Black Cat", mode: .comic)
    let anchorData = try generationTestPNG(32)
    let editData = try generationTestPNG(64)
    let provider = MockAnchorTrackingImageProvider(anchorData: anchorData, editData: editData, editLimit: 1)

    // Draw k08 first when frames/ is completely empty (e.g. 03:00 sorted first in sidebar)
    let firstRec = try await GenerationOrchestrator.generate(
        workspace: ws,
        provider: provider,
        targetFrameID: "k08",
        anchorOnly: true
    )
    #expect(firstRec.count == 1)
    #expect(firstRec[0].frameID == "k08")
    #expect(firstRec[0].mode == "anchor")
    let approved = try await GenerationOrchestrator.generate(workspace: ws, provider: provider, anchorOnly: true)
    #expect(approved.isEmpty)

    // Save k01 before interrupting the batch so the workspace must remember k08 on reopen.
    await #expect(throws: MockAnchorTrackingImageProvider.PlannedFailure.self) {
        _ = try await GenerationOrchestrator.generate(workspace: ws, provider: provider)
    }
    #expect(await provider.editAnchors == [anchorData])
    #expect(ws.resolveFrameURL(for: "k01") != nil)
    #expect(ws.resolveFrameURL(for: "k02") == nil)

    let reopened = try ProjectWorkspace.open(at: dir)
    let resumedProvider = MockAnchorTrackingImageProvider(anchorData: anchorData, editData: editData)
    let rest = try await GenerationOrchestrator.generate(
        workspace: reopened,
        provider: resumedProvider
    )
    #expect(rest.map(\.frameID) == ["k02", "k03", "k04", "k05", "k06", "k07"])
    #expect(rest.allSatisfy { $0.mode.hasPrefix("edit_from_") })
    #expect(await resumedProvider.editAnchors == Array(repeating: anchorData, count: 6))

    let rework = try await GenerationOrchestrator.generate(
        workspace: reopened,
        provider: resumedProvider,
        targetFrameID: "k01"
    )
    #expect(rework.first?.archivedPreviousPath != nil)
    #expect(await resumedProvider.editAnchors.last == editData)
    #expect(await resumedProvider.lastContinuityAnchor == anchorData)
}

@Test("An explicit anchor overrides the saved first frame")
func orchestratorUsesExplicitAnchorWhenSet() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-explicit-anchor-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }

    let workspace = try ProjectWorkspace.initialize(at: dir, title: "Explicit Anchor", mode: .comic)
    let implicitAnchor = try generationTestPNG(32)
    let explicitAnchor = try generationTestPNG(64)
    let provider = MockAnchorTrackingImageProvider(anchorData: implicitAnchor, editData: explicitAnchor)
    _ = try await GenerationOrchestrator.generate(workspace: workspace, provider: provider, targetFrameID: "k08")

    try explicitAnchor.write(to: workspace.referencesDirectory.appendingPathComponent("provided.png"))
    var recipe = try workspace.loadRecipe()
    recipe.references = ReferenceAssetsConfig(anchorImage: "references/provided.png")
    try workspace.saveRecipe(recipe)
    _ = try await GenerationOrchestrator.generate(workspace: workspace, provider: provider, targetFrameID: "k01")
    #expect(await provider.editAnchors == [explicitAnchor])

    recipe.references = nil
    try workspace.saveRecipe(recipe)
    _ = try await GenerationOrchestrator.generate(workspace: workspace, provider: provider, targetFrameID: "k02")
    #expect(await provider.editAnchors == [explicitAnchor, implicitAnchor])
}

@Test("The first imported frame becomes the anchor and an explicit full batch draws it first")
func orchestratorKeepsImportedAnchorAndRebuildsAllWithOneAnchor() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-imported-anchor-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }

    let workspace = try ProjectWorkspace.initialize(at: dir, title: "Imported Anchor", mode: .comic)
    let importedAnchor = try generationTestPNG(32)
    let replacementAnchor = try generationTestPNG(64)
    let editData = try generationTestPNG(96)
    try workspace.saveFrameImage(importedAnchor, for: "k08")
    try workspace.saveFrameImage(editData, for: "k01")

    let provider = MockAnchorTrackingImageProvider(anchorData: replacementAnchor, editData: editData)
    let recipe = try workspace.loadRecipe()
    let missingIDs = try GenerationOrchestrator.plannedFrameIDs(workspace: workspace, recipe: recipe)
    let reviewed = try GenerationOrchestrator.reviewImageInputs(
        workspace: workspace, recipe: recipe, targetFrameID: nil, frameIDs: missingIDs
    )
    let complementaryFrames = try await GenerationOrchestrator.generate(
        workspace: workspace, provider: provider,
        approvedFrameIDs: missingIDs, approvedRecipe: recipe, approvedImageInputs: reviewed
    )
    #expect(complementaryFrames.count == 6)
    #expect(await provider.editAnchors == Array(repeating: importedAnchor, count: 6))

    let rebuiltFrames = try await GenerationOrchestrator.generate(
        workspace: workspace,
        provider: provider,
        skipExisting: false
    )
    #expect(rebuiltFrames.map(\.frameID) == ["k08", "k01", "k02", "k03", "k04", "k05", "k06", "k07"])
    #expect(rebuiltFrames.allSatisfy { $0.archivedPreviousPath != nil })
    #expect(Array(await provider.editAnchors.suffix(7)) == Array(repeating: replacementAnchor, count: 7))
}

@Test("Missing or stale anchor choices fall back to an existing recipe frame", arguments: ["", "k07", "old", "../../k08"])
func orchestratorRecoversAnchorSelection(selection: String) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-anchor-recovery-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }

    let workspace = try ProjectWorkspace.initialize(at: dir, title: "Legacy Anchor", mode: .comic)
    let selectionURL = workspace.referencesDirectory.appendingPathComponent("anchor-frame.txt")
    let anchorData = try generationTestPNG(32)
    let editData = try generationTestPNG(64)
    try anchorData.write(to: workspace.framesDirectory.appendingPathComponent("k08.png"))
    try editData.write(to: workspace.framesDirectory.appendingPathComponent("old.png"))
    if !selection.isEmpty {
        try Data(selection.utf8).write(to: selectionURL)
    }
    let originalRecipe = try Data(contentsOf: workspace.recipeURL)

    let provider = MockAnchorTrackingImageProvider(anchorData: anchorData, editData: editData)
    _ = try await GenerationOrchestrator.generate(workspace: workspace, provider: provider, targetFrameID: "k01")

    #expect(await provider.editAnchors == [anchorData])
    #expect(try String(contentsOf: selectionURL, encoding: .utf8) == "k08\n")
    #expect(try Data(contentsOf: workspace.recipeURL) == originalRecipe)
}

private actor MockAnchorTrackingImageProvider: ImageEditProvider {
    struct PlannedFailure: Error {}

    let identifier = "mock-tracking"
    let anchorData: Data
    let editData: Data
    let editLimit: Int?
    private(set) var editAnchors: [Data] = []
    private(set) var lastContinuityAnchor: Data?

    init(anchorData: Data, editData: Data, editLimit: Int? = nil) {
        self.anchorData = anchorData
        self.editData = editData
        self.editLimit = editLimit
    }

    func generateAnchor(_ request: AnchorGenerationRequest) async throws -> GeneratedImage {
        GeneratedImage(data: anchorData, mimeType: "image/png")
    }

    func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage {
        if let editLimit, editAnchors.count >= editLimit {
            throw PlannedFailure()
        }
        editAnchors.append(request.primaryImage.data)
        lastContinuityAnchor = request.continuityAnchor?.data
        return GeneratedImage(data: editData, mimeType: "image/png")
    }
}

@Test("Each image API sends the existing panel first and includes each distinct continuity image once",
      arguments: ["openai", "interactions", "generateContent"])
func revisionAttachments(api: String) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-revision-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let workspace = try ProjectWorkspace.initialize(at: dir, title: "Revisions", mode: .comic)
    let primary = try generationTestPNG(32)
    let anchor = try generationTestPNG(64)
    let previous = try generationTestPNG(96)
    let character = try generationTestPNG(128)
    let replacement = try generationTestPNG(160)
    try workspace.saveFrameImage(anchor, for: "k01")
    try workspace.saveFrameImage(previous, for: "k02")
    try workspace.saveFrameImage(primary, for: "k03")
    try anchor.write(to: workspace.referencesDirectory.appendingPathComponent("duplicate.png"))
    try character.write(to: workspace.referencesDirectory.appendingPathComponent("character.png"))
    var recipe = try workspace.loadRecipe()
    recipe.references = ReferenceAssetsConfig(characterSheets: ["references/duplicate.png", "references/character.png"])
    recipe.keyframes[2].promptOverride = "A custom storyboard panel."
    try workspace.saveRecipe(recipe)
    let response = try mockRevisionResponse(api: api, image: replacement)
    let transport = MockHTTPTransport { _ in HTTPResponseData(statusCode: 200, body: response) }
    let provider: any ImageEditProvider = api == "openai"
        ? OpenAIImageProvider(apiKey: "offline-test", transport: transport)
        : GeminiImageProvider(apiKey: "offline-test", apiStyle: try #require(GeminiAPIStyle(rawValue: api)), transport: transport)

    let reviewed = try GenerationOrchestrator.reviewImageInputs(
        workspace: workspace, recipe: recipe, targetFrameID: "k03", frameIDs: ["k03"]
    )
    #expect(reviewed.kinds == [.existingFrame, .anchor, .previousFrame, .characterReference])
    let results = try await GenerationOrchestrator.generate(
        workspace: workspace, provider: provider, targetFrameID: "k03",
        approvedFrameIDs: ["k03"], approvedRecipe: recipe, approvedImageInputs: reviewed,
        redrawInstruction: "Restore the white paws."
    )

    #expect(transport.requests.count == 1)
    let request = try #require(transport.requests.first)
    let body = try #require(request.httpBody)
    let prompt: String
    let expected = [primary, anchor, previous, character]
    if api == "openai" {
        #expect(request.url?.path.hasSuffix("/images/edits") == true)
        let multipart = String(decoding: body, as: UTF8.self)
        var end = body.startIndex
        for (index, bytes) in expected.enumerated() {
            let header = Data("filename=\"ref_\(index).png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
            let part = header + bytes + Data("\r\n".utf8)
            let match = try #require(body.range(of: part, in: end..<body.endIndex))
            end = match.upperBound
            #expect(body.range(of: bytes, in: end..<body.endIndex) == nil)
        }
        #expect(multipart.components(separatedBy: "name=\"image[]\"").count == 5)
        #expect(multipart.contains("\r\n\r\n1536x864\r\n"))
        #expect(!multipart.contains("name=\"response_format\""))
        prompt = multipart
    } else {
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let parts: [[String: Any]]
        if api == "interactions" {
            parts = try #require(payload["input"] as? [[String: Any]])
            #expect(parts.dropLast().compactMap { $0["data"] as? String } == expected.map { $0.base64EncodedString() })
        } else {
            let contents = try #require(payload["contents"] as? [[String: Any]])
            parts = try #require(contents.first?["parts"] as? [[String: Any]])
            #expect(parts.dropLast().compactMap { ($0["inline_data"] as? [String: String])?["data"] }
                == expected.map { $0.base64EncodedString() })
        }
        #expect(parts.count == 5)
        prompt = try #require(parts.last?["text"] as? String)
    }
    #expect(prompt.contains("Edit image 1"))
    #expect(prompt.contains("image 2: project anchor, image 3: preceding panel, image 4: character reference"))
    #expect(prompt.contains("A custom storyboard panel."))
    #expect(prompt.contains("Revision for this frame only: Restore the white paws."))
    let result = try #require(results.first)
    #expect(result.mode == "edit_existing_frame")
    let historyPath = try #require(result.archivedPreviousPath)
    #expect(try Data(contentsOf: URL(fileURLWithPath: historyPath)) == primary)
    #expect(try Data(contentsOf: URL(fileURLWithPath: result.outputPath)) == replacement)
    #expect(try workspace.loadRecipe() == recipe)
}

@Test("Revising the selected anchor without a note edits the anchor itself", arguments: ["k01", "k08"])
func revisionOfAnchor(id: String) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-revision-anchor-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let workspace = try ProjectWorkspace.initialize(at: dir, title: "Anchor revision", mode: .comic)
    let existing = try generationTestPNG(32)
    try workspace.saveFrameImage(existing, for: id)
    let refined = try generationTestPNG(64)
    let provider = MockAnchorTrackingImageProvider(anchorData: refined, editData: refined)
    let records = try await GenerationOrchestrator.generate(workspace: workspace, provider: provider, targetFrameID: id)
    #expect(records.first?.mode == "edit_existing_frame")
    #expect(await provider.editAnchors == [existing])
    #expect(await provider.lastContinuityAnchor == nil)
    #expect(try workspace.resolveAnchorFrameID(for: workspace.loadRecipe()) == id)
}

@Test("An external replacement at any approved input path prevents a paid request",
      arguments: ["k01", "k02", "k03", "character"])
func changedApprovedRevisionInputs(file: String) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-revision-review-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let workspace = try ProjectWorkspace.initialize(at: dir, title: "Reviewed revision", mode: .comic)
    for (id, shade): (String, UInt8) in [("k01", 32), ("k02", 64), ("k03", 96)] {
        try workspace.saveFrameImage(generationTestPNG(shade), for: id)
    }
    let character = workspace.referencesDirectory.appendingPathComponent("character.png")
    try generationTestPNG(128).write(to: character)
    var recipe = try workspace.loadRecipe()
    recipe.references = ReferenceAssetsConfig(characterSheets: ["references/character.png"])
    try workspace.saveRecipe(recipe)
    let reviewed = try GenerationOrchestrator.reviewImageInputs(
        workspace: workspace, recipe: recipe, targetFrameID: "k03", frameIDs: ["k03"]
    )
    let url = file == "character" ? character : try #require(workspace.resolveFrameURL(for: file))
    try generationTestPNG(160).write(to: url, options: .atomic)

    let transport = MockHTTPTransport { _ in
        Issue.record("An image request escaped review")
        return HTTPResponseData(statusCode: 400, body: Data())
    }
    let provider = GeminiImageProvider(apiKey: "offline-test", transport: transport)
    await #expect(throws: ProviderError.self) {
        try await GenerationOrchestrator.generate(
            workspace: workspace, provider: provider, targetFrameID: "k03", approvedImageInputs: reviewed
        )
    }
    #expect(transport.requests.isEmpty)
    #expect(try workspace.listHistory(for: "k03").isEmpty)
}

@Test("A concurrent external edit is preserved if a paid revision response arrives afterwards")
func revisionDoesNotOverwriteChangedTarget() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-revision-race-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let workspace = try ProjectWorkspace.initialize(at: dir, title: "Concurrent revision", mode: .comic)
    let original = try workspace.saveFrameImage(generationTestPNG(32), for: "k01")
    let replacement = try generationTestPNG(64)
    let response = try mockRevisionResponse(api: "interactions", image: generationTestPNG(96))
    let transport = MockHTTPTransport { _ in
        try replacement.write(to: original.frameURL, options: .atomic)
        return HTTPResponseData(statusCode: 200, body: response)
    }
    let provider = GeminiImageProvider(apiKey: "offline-test", transport: transport)
    await #expect(throws: ProviderError.self) {
        try await GenerationOrchestrator.generate(workspace: workspace, provider: provider, targetFrameID: "k01")
    }
    #expect(transport.requests.count == 1)
    #expect(try Data(contentsOf: original.frameURL) == replacement)
    #expect(try workspace.listHistory(for: "k01").isEmpty)
}

private func mockRevisionResponse(api: String, image: Data) throws -> Data {
    let base64 = image.base64EncodedString()
    let response: [String: Any]
    switch api {
    case "openai":
        response = ["data": [["b64_json": base64]]]
    case "interactions":
        response = ["outputs": [["type": "image", "mime_type": "image/png", "data": base64]]]
    default:
        response = ["candidates": [["content": ["parts": [["inlineData": ["mimeType": "image/png", "data": base64]]]]]]]
    }
    return try JSONSerialization.data(withJSONObject: response)
}
