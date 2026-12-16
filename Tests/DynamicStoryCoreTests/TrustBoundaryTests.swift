import Foundation
import Testing
@testable import DynamicStoryCore

@Suite("Project and credential trust boundaries")
struct TrustBoundaryTests {
    @Test("Legacy provider URLs never round-trip and share copies contain only creative data")
    func legacyRecipe() throws {
        let project = Recipe.defaultTemplate(title: "Summer", mode: .comic)
        let data = try JSONEncoder().encode(project)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(old["providers"] == nil)
        old["providers"] = [
            "imageProvider": ["kind": "gemini", "apiStyle": "generateContent", "model": "old-image",
                              "baseURL": "https://example.invalid/?token=legacy-secret"],
            "storyteller": ["model": "old-story", "baseURL": "https://legacy-secret@example.invalid"],
        ]
        old["references"] = ["anchorImage": "references/anchor.png", "characterSheets": ["references/private.jpg"]]
        let parsed = try JSONDecoder().decode(Recipe.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(parsed.providers?.storyteller?.model == "old-story")
        #expect(parsed.providers?.imageProvider.model == "old-image")
        #expect(parsed.providers?.imageProvider.baseURL == nil)
        #expect(parsed.providers?.storyteller?.baseURL == "")
        let saved = String(decoding: try JSONEncoder().encode(parsed), as: UTF8.self)
        #expect(!saved.contains("legacy-secret"))
        #expect(!saved.contains("baseURL"))
        #expect(parsed.exportSanitized() == project)
        #expect(RecipeValidator.validate(parsed).issues.contains { $0.code == "LEGACY_PROVIDER_SETTINGS" })
    }

    @Test("Only the matching official storyteller may reuse an image-provider key")
    func endpointIsolation() throws {
        let store = InMemoryCredentialStore(initial: [.storyteller: "legacy", .customImage: "legacy-gateway",
                                                      .gemini: "google-image", .openai: "openai-image"])
        func credentials(_ account: CredentialAccount, _ base: String) throws -> EndpointCredentials {
            try EndpointCredentials(account: account, baseURL: base, store: store, environment: [:])
        }
        let google = try credentials(.storyteller, StorytellerConfig().baseURL + "/")
        let openai = try credentials(.storyteller, OpenAIImageProvider.defaultBaseURL)
        #expect(try google.resolve() == "google-image")
        #expect(google.status().reusedAccount == .gemini)
        #expect(try openai.resolve() == "openai-image")
        #expect(openai.status().reusedAccount == .openai)
        #expect(try google.getSecret() == nil)
        try google.setSecret("dedicated")
        #expect(google.status().reusedAccount == nil)
        #expect(try google.resolve() == "dedicated")
        try google.deleteSecret()
        #expect(try google.resolve() == "google-image")
        #expect(try store.getSecret(for: .storyteller) == "legacy")

        let other = try credentials(.storyteller, "https://api.openai.com.example.invalid/v1")
        #expect(throws: CredentialError.self) { try other.resolve() }
        let gateway = try credentials(.customImage, "https://gateway.invalid/v1")
        #expect(!gateway.status().configured)
        try gateway.setSecret("gateway-only")
        #expect(try credentials(.customImage, "https://GATEWAY.invalid/v1/").resolve() == "gateway-only")
        #expect(try !credentials(.customImage, "https://gateway.invalid/v2").status().configured)
        #expect(try !credentials(.customImage, "https://gateway.invalid:8443/v1").status().configured)
        #expect(try !credentials(.gemini, "https://gateway.invalid/v1").status().configured)
    }

    @Test("Vendor environment variables cannot implicitly select another vendor or a private gateway")
    func explicitEnvironment() throws {
        let store = InMemoryCredentialStore()
        let environment = ["OPENAI_API_KEY": "openai", "DSW_STORYTELLER_API_KEY": "story",
                           "DSW_CUSTOM_IMAGE_API_KEY": "custom"]
        let defaultStory = try EndpointCredentials(account: .storyteller, baseURL: StorytellerConfig().baseURL,
                                                   store: store, environment: environment)
        #expect(!defaultStory.status().configured)
        #expect(throws: CredentialError.self) { try defaultStory.resolve() }
        let gateway = "http://127.0.0.1:12345/v1"
        for account in [CredentialAccount.gemini, .storyteller] {
            let local = try EndpointCredentials(account: account, baseURL: gateway, store: store, environment: environment)
            #expect(!local.status().configured)
            let explicit = try EndpointCredentials(account: account, baseURL: gateway, allowExplicitEnvironment: true,
                                                   store: store, environment: environment)
            #expect(try explicit.resolve() == (account == .gemini ? "custom" : "story"))
            #expect(explicit.status().environmentVariable == (account == .gemini ? "DSW_CUSTOM_IMAGE_API_KEY" : "DSW_STORYTELLER_API_KEY"))
        }
    }

    @Test("Invalid endpoints never disclose their credentials or reach the transport")
    func invalidEndpoints() async throws {
        for url in ["https://example.invalid/v1?token=private-value", "https://private-value@example.invalid",
                    "https://example.invalid/#private-value", "http://example.invalid", "file:///tmp/file", ""] {
            do {
                _ = try ServiceEndpoint.validated(url)
                Issue.record("Unexpected valid service address")
            } catch {
                #expect(!error.localizedDescription.contains("private-value"))
            }
            let result = await CredentialValidator.verify(account: .storyteller, apiKey: "fake-key",
                                                          baseURLOverride: url, transport: UnexpectedTransport())
            #expect(result.state == .invalid)
            #expect(!result.message.contains("private-value"))
        }
    }

    @Test("Project references reject traversal, linked ancestors, unsafe files and swaps after approval")
    func referencePaths() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let ws = try ProjectWorkspace.initialize(at: root.appendingPathComponent("project"), title: "Safe", mode: .comic)
        let external = root.appendingPathComponent("other.png")
        try Data("outside".utf8).write(to: external)
        let fm = FileManager.default
        let approved = ws.referencesDirectory.appendingPathComponent("photo.jpg")
        try Data("inside".utf8).write(to: approved)
        let file = try #require(try ws.resolveReferenceImageURL("references/photo.jpg"))
        #expect(try ws.referenceImageInput(at: file, label: "test").data == Data("inside".utf8))
        try fm.removeItem(at: approved)
        try fm.createSymbolicLink(at: approved, withDestinationURL: external)
        try fm.createSymbolicLink(at: ws.referencesDirectory.appendingPathComponent("linked"), withDestinationURL: root)
        try fm.linkItem(at: external, to: ws.referencesDirectory.appendingPathComponent("hard.png"))
        #expect(throws: WorkspaceError.self) { try ws.referenceImageInput(at: file, label: "test") }
        #expect(throws: WorkspaceError.self) { try ws.referenceImageInput(at: external, label: "test") }
        var recipe = try ws.loadRecipe()
        for path in ["../other.png", external.path, "file:///tmp/photo.png", "references/../other.png",
                     "references/linked/other.png", "references/photo.jpg", "references/hard.png",
                     "project.json", "references/other\0.png"] {
            #expect(throws: WorkspaceError.self) { try ws.resolveReferenceImageURL(path) }
            recipe.references = ReferenceAssetsConfig(anchorImage: path, characterSheets: [path])
            let report = RecipeValidator.validate(recipe, workspace: ws)
            #expect(!report.isValid)
            #expect(report.issues.filter { $0.code == "UNSAFE_REFERENCE_PATH" }.count == 2)
        }
        recipe.references = ReferenceAssetsConfig(anchorImage: "references/absent.png")
        let report = RecipeValidator.validate(recipe, workspace: ws)
        #expect(report.isValid)
        #expect(report.issues.contains { $0.code == "MISSING_ANCHOR_REFERENCE" })
        let id = recipe.keyframes[0].id
        try fm.createSymbolicLink(at: ws.framesDirectory.appendingPathComponent("\(id).png"), withDestinationURL: external)
        #expect(ws.resolveFrameURL(for: id) == nil)
        #expect(!RecipeValidator.validate(recipe, workspace: ws).isValid)
        #expect(throws: WorkspaceError.self) { try ws.saveFrameImage(Data(), for: id) }
        #expect(try Data(contentsOf: external) == Data("outside".utf8))
    }

    @Test("Saving a candidate and a failed extension switch preserve active and historical images")
    func candidateAndRestore() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let ws = try ProjectWorkspace.initialize(at: root, title: "Versions", mode: .comic)
        let id = "k01"
        let candidate = try ws.saveCandidate(Data("first".utf8), for: id, fileExtension: "jpg")
        #expect(ws.resolveFrameURL(for: id) == nil)
        let version = try #require(try ws.listHistory(for: id).first)
        let live = try ws.saveFrameImage(Data("second".utf8), for: id)
        let blocked = ws.framesDirectory.appendingPathComponent("k01.jpg")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        #expect(throws: WorkspaceError.self) { try ws.restoreHistory(version, for: id) }
        #expect(try Data(contentsOf: live.frameURL) == Data("second".utf8))
        try FileManager.default.removeItem(at: blocked)
        let restored = try ws.restoreHistory(version, for: id)
        #expect(try Data(contentsOf: restored.frameURL) == Data("first".utf8))
        #expect(try Data(contentsOf: candidate) == Data("first".utf8))
        let archived = try #require(restored.archivedPreviousURL)
        #expect(try Data(contentsOf: archived) == Data("second".utf8))
        #expect(!FileManager.default.fileExists(atPath: live.frameURL.path))
    }

    private func temporaryRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dsw-trust-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private struct UnexpectedTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponseData {
        Issue.record("A request reached the transport unexpectedly")
        throw URLError(.badURL)
    }
}

extension TrustBoundaryTests {
    @Test("v1 accepts a lone anchor or storyteller while retaining the other creative settings")
    func optionalLegacySections() throws {
        let project = Recipe.defaultTemplate(title: "Legacy", mode: .lighting)
        let data = try JSONEncoder().encode(project)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["references"] = ["anchorImage": "references/scene.jpg"]
        old["providers"] = ["storyteller": ["baseURL": "https://ignored.invalid", "model": "old-story"]]
        let parsed = try JSONDecoder().decode(Recipe.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(parsed.references?.anchorImage == "references/scene.jpg")
        #expect(parsed.references?.characterSheets == [])
        #expect(parsed.providers?.storyteller?.model == "old-story")
        #expect(parsed.providers?.storyteller?.baseURL == "")
        #expect(parsed.exportSanitized() == project)
        old["references"] = ["characterSheets": 123]
        let malformed = try JSONSerialization.data(withJSONObject: old)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Recipe.self, from: malformed) }
    }

    @Test("Service diagnostics retain the rejection category without printing arbitrary messages or signed queries")
    func safeProviderErrors() async throws {
        let marker = "private-test-detail"
        let link = "https://example.invalid/image?signature=\(marker)"
        let http = DiagnosticTransport(text: #"{"error":{"code":"content_policy_violation","message":"\#(link)"}}"#)
        let noImage = DiagnosticTransport(status: 200, text: #"{"outputs":[{"type":"text","text":"\#(link)"}]}"#)
        let blocked = DiagnosticTransport(status: 200, text: #"{"promptFeedback":{"blockReason":"SAFETY","message":"\#(link)"}}"#)
        let providers: [any ImageEditProvider] = [
            GeminiImageProvider(apiKey: "mock", transport: http),
            OpenAIImageProvider(apiKey: "mock", transport: http),
            GeminiImageProvider(apiKey: "mock", transport: noImage),
            GeminiImageProvider(apiKey: "mock", apiStyle: .generateContent, transport: blocked),
        ]
        for provider in providers {
            do {
                _ = try await provider.generateAnchor(AnchorGenerationRequest(prompt: "test"))
                Issue.record("Unexpected success")
            } catch let error as ProviderError {
                #expect(!error.localizedDescription.contains(marker))
                if case .httpError(let code, _, let hint) = error {
                    #expect(code == 403)
                    #expect(hint?.contains("Content policy") == true)
                } else if case .noImageReturned(let note) = error {
                    #expect(note?.contains("prompt") == true)
                } else {
                    Issue.record("Unexpected error category")
                }
            }
        }

        let network = DiagnosticTransport(status: 0, text: link)
        let result = await CredentialValidator.verify(account: .storyteller, apiKey: "mock", transport: network)
        #expect(result.state == .networkError)
        #expect(!result.message.contains(marker))
        do {
            _ = try await OpenAICompatibleStoryteller(apiKey: "mock", transport: network)
                .generateRecipeDraft(StoryboardRequest(idea: "Test", mode: .comic))
            Issue.record("Unexpected success")
        } catch let error as URLError {
            #expect(error.code == .timedOut)
            #expect(!error.localizedDescription.contains(marker))
        }
    }
}

private struct DiagnosticTransport: HTTPTransport {
    var status = 403
    let text: String
    func send(_ request: URLRequest) async throws -> HTTPResponseData {
        if status == 0 {
            throw URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey: text])
        }
        return HTTPResponseData(statusCode: status, body: Data(text.utf8))
    }
}

extension TrustBoundaryTests {
    @Test("Sharing cannot replace the active recipe through a path alias, a symlink or a hard link")
    func shareDestination() throws {
        let root = try temporaryRoot()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let ws = try ProjectWorkspace.initialize(at: root.appendingPathComponent("project"), title: "Source", mode: .comic)
        var recipe = try ws.loadRecipe()
        recipe.references = ReferenceAssetsConfig(anchorImage: "references/user.png")
        recipe.providers = ProviderSettings()
        try ws.saveRecipe(recipe)
        let original = try Data(contentsOf: ws.recipeURL)
        let link = root.appendingPathComponent("file-link.json")
        let folderLink = root.appendingPathComponent("folder-link")
        try fm.createSymbolicLink(at: link, withDestinationURL: ws.recipeURL)
        try fm.createSymbolicLink(at: folderLink, withDestinationURL: ws.rootURL)
        for url in [ws.recipeURL, ws.rootURL.appendingPathComponent("frames/../project.json"),
                    folderLink.appendingPathComponent("project.json"), link, root.appendingPathComponent("share.png")] {
            #expect(throws: InvalidRecipeDestination.self) { try ws.exportSharedRecipe(to: url) }
            #expect(try Data(contentsOf: ws.recipeURL) == original)
        }
        let hardLink = root.appendingPathComponent("hard-link.json")
        try fm.linkItem(at: ws.recipeURL, to: hardLink)
        #expect(throws: InvalidRecipeDestination.self) { try ws.exportSharedRecipe(recipe, to: hardLink) }
        #expect(throws: InvalidRecipeDestination.self) { try ws.exportSharedRecipe(to: hardLink) }
        #expect(try Data(contentsOf: ws.recipeURL) == original)
        try fm.removeItem(at: hardLink)
        let output = root.appendingPathComponent("other/project.json")
        let saved = try ws.exportSharedRecipe(to: output)
        #expect(saved.references == nil)
        #expect(saved.providers == nil)
        recipe.title = "In-memory change"
        try ws.exportSharedRecipe(recipe, to: output)
        let copy = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: output))
        #expect(copy == recipe.exportSanitized())
        #expect(try Data(contentsOf: ws.recipeURL) == original)
    }

    @Test("Rate limits and non-list successes leave keys unconfirmed without retries")
    func serviceVerification() async throws {
        let store = InMemoryCredentialStore()
        let creds = try EndpointCredentials(account: .gemini, baseURL: GeminiImageProvider.defaultBaseURL,
                                            store: store, environment: [:])
        try creds.setSecret("mock")
        let cases: [(Int, String, CredentialVerificationState)] = [
            (429, "private response", .rateLimited),
            (200, "<html>not a service</html>", .unconfirmed),
            (204, "", .unconfirmed),
            (200, #"{"error":{"code":429},"data":[]}"#, .unconfirmed),
            (200, #"{"data":[{"title":"unexpected"}]}"#, .unconfirmed),
            (200, #"{"models":[]}"#, .valid),
            (200, #"{"data":[{"id":"known"}]}"#, .valid),
        ]
        for (code, text, expected) in cases {
            let transport = CheckTransport(status: code, text: text)
            let result = await creds.verify(transport: transport)
            #expect(result.state == expected)
            #expect(result.httpStatusCode == code)
            #expect(!result.message.contains("private response"))
            #expect(await transport.requests.count == 1)
            #expect(try creds.getSecret() == "mock")
        }
    }

    @Test("Saving verifies that endpoint's own key while normal verification keeps environment priority")
    func verifyNewStoredKey() async throws {
        let store = InMemoryCredentialStore()
        let creds = try EndpointCredentials(account: .openai, baseURL: OpenAIImageProvider.defaultBaseURL,
                                            store: store, environment: ["OPENAI_API_KEY": "mock-env"])
        let transport = CheckTransport(status: 200, text: #"{"data":[]}"#)
        let none = await creds.verify(storedOnly: true, transport: transport)
        #expect(none.state == .unconfigured)
        #expect(await transport.requests.isEmpty)
        try creds.setSecret("mock-saved")
        #expect(creds.hasStoredSecret)
        #expect(creds.status().source == .environment)
        _ = await creds.verify(storedOnly: true, transport: transport)
        _ = await creds.verify(transport: transport)
        let requests = await transport.requests
        #expect(requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer mock-saved", "Bearer mock-env"])
        #expect(requests.allSatisfy { $0.url?.absoluteString == OpenAIImageProvider.defaultBaseURL + "/models" })
        let other = try EndpointCredentials(account: .openai, baseURL: "https://example.invalid/v1",
                                            store: store, environment: ["OPENAI_API_KEY": "mock-env"])
        #expect(!other.hasStoredSecret)
        #expect(await other.verify(storedOnly: true, transport: transport).state == .unconfigured)
        #expect(await transport.requests.count == 2)
    }
}

private actor CheckTransport: HTTPTransport {
    let status: Int
    let text: String
    private(set) var requests: [URLRequest] = []
    init(status: Int, text: String) {
        self.status = status
        self.text = text
    }
    func send(_ request: URLRequest) async throws -> HTTPResponseData {
        requests.append(request)
        return HTTPResponseData(statusCode: status, body: Data(text.utf8))
    }
}
