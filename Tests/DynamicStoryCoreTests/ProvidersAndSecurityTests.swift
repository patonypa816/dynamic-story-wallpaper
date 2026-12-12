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
    let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
    let respJSON: [String: Any] = [
        "steps": [[
            "type": "model_output",
            "content": [["type": "image", "mime_type": "image/png", "data": fakePNG.base64EncodedString()]]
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

    // Rework single frame k01 -> previous version archived
    let reworkRecords = try await GenerationOrchestrator.generate(
        workspace: ws,
        provider: provider,
        targetFrameID: "k01"
    )
    #expect(reworkRecords.count == 1)
    #expect(reworkRecords[0].archivedPreviousPath != nil)
    #expect(try ws.listHistory(for: "k01").count == 1)

    // Generate remaining with skipExisting: true -> must NOT regenerate k01
    let remainingRecords = try await GenerationOrchestrator.generate(
        workspace: ws,
        provider: provider,
        skipExisting: true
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

@Test("GenerationOrchestrator allows drawing any non-k01 frame first as anchor and edits remaining frames from it")
func orchestratorAllowsAnyFrameFirstAsAnchor() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-any-first-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }

    let ws = try ProjectWorkspace.initialize(at: dir, title: "Black Cat", mode: .comic)
    let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0A, 0x01])
    let provider = MockAnchorTrackingImageProvider(payload: fakePNG)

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

    // Now generate remaining frames with skipExisting: true; k01 must edit from k08 (not fail or re-anchor!)
    let rest = try await GenerationOrchestrator.generate(
        workspace: ws,
        provider: provider,
        skipExisting: true
    )
    #expect(rest.count == 7)
    #expect(!rest.contains(where: { $0.frameID == "k08" }))
    #expect(rest.allSatisfy { $0.mode.hasPrefix("edit_from_") })
}

private struct MockAnchorTrackingImageProvider: ImageEditProvider {
    let identifier = "mock-tracking"
    let payload: Data

    func generateAnchor(_ request: AnchorGenerationRequest) async throws -> GeneratedImage {
        GeneratedImage(data: payload, mimeType: "image/png")
    }

    func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage {
        GeneratedImage(data: payload, mimeType: "image/png")
    }
}
