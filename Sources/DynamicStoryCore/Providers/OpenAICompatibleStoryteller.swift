import Foundation

/// OpenAI Chat Completions compatible storyteller provider.
/// Works with OpenAI, Gemini OpenAI endpoint, DeepSeek, Bailian, Volcengine Ark, and local Ollama.
public struct OpenAICompatibleStoryteller: StorytellerProvider {
    public let identifier = "openai-compatible-storyteller"
    public let apiKey: String
    public let baseURL: String
    public let model: String
    public let transport: any HTTPTransport

    public init(
        apiKey: String,
        baseURL: String = "https://generativelanguage.googleapis.com/v1beta/openai",
        model: String = "gemini-4-hydrogen",
        transport: any HTTPTransport = URLSessionHTTPTransport(timeoutInterval: 120)
    ) {
        self.apiKey = apiKey
        self.baseURL = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.model = model
        self.transport = transport
    }

    public func generateDirections(_ request: StoryboardRequest) async throws -> [CreativeDirection] {
        let systemPrompt = """
        You are a creative director for 24-hour macOS dynamic wallpapers. The user message is JSON containing the user's idea.
        Return only a JSON object with a "directions" array of exactly three distinct text-only creative directions for \(request.mode.rawValue) mode.
        Each direction must contain five nonempty strings: title (short), summary (one or two sentences about the concept and how the day unfolds), artStyle (medium, palette, and visual texture), characterGuide (subjects' persistent visual details, or clearly state that the scene is unpopulated), and sceneGuide (setting, geometry, signature props, and camera framing to keep consistent).
        Make each title, summary, and approach distinct. Develop the user's idea through different visual or narrative approaches, not rephrasings of the same concept.
        Match the language of the user's idea in all five fields. Use the same script where applicable.
        \(modeRule(for: request.mode))
        Design a 16:9 desktop composition. \(PromptComposer.macOSSafeAreaRule)
        Do not generate images, storyboard panels, technical configuration, or file paths.
        """
        let content = try await completeJSON(
            systemPrompt: systemPrompt,
            brief: CreativeBrief(idea: request.idea, direction: nil)
        )
        guard let response = try? JSONDecoder().decode(DirectionsResponse.self, from: content),
              response.directions.count == 3,
              response.directions.allSatisfy(\.hasCompleteText),
              Set(response.directions.map { normalizedText($0.title) }).count == 3,
              Set(response.directions.map { normalizedText($0.summary) }).count == 3 else {
            throw ProviderError.invalidResponse("Expected three distinct creative directions with a title, summary, art style, character guide, and scene guide.")
        }
        return response.directions
    }

    public func generateRecipeDraft(_ request: StoryboardRequest) async throws -> Recipe {
        let minimumFrames = request.mode == .lighting ? 2 : 1
        guard (minimumFrames...1440).contains(request.frameCount) else {
            throw ProviderError.invalidResponse("Storyboard requests for \(request.mode.rawValue) mode need between \(minimumFrames) and 1440 frames.")
        }
        if let direction = request.direction, !direction.hasCompleteText {
            throw ProviderError.invalidResponse("The chosen creative direction is incomplete.")
        }
        let countRule = request.requiresExactFrameCount ? "exactly \(request.frameCount)" : "about \(request.frameCount)"
        let referenceRule = request.direction == nil ? ", and optionally a reference strategy (\"anchor\" or \"anchor+prev\")" : ""
        let systemPrompt = """
        You are a storyboard director for 24-hour macOS dynamic wallpapers. The user message is JSON containing the original idea and, when selected, a creative direction.
        Return only a JSON object with these fields:
        - schemaVersion: 1
        - title: concise project title
        - mode: "\(request.mode.rawValue)"
        - styleBible: { artStyle, lockedElements (array of strings), safeAreaRule, characterGuide, sceneGuide }, with each guide describing consistent visual details
        - keyframes: \(countRule) objects, each with a unique ASCII id ("k01", "k02", ...), a unique HH:MM time, a light description, and an action description\(referenceRule). Sort from earliest to latest. Make frames cover both daylight and the night interval of \(request.nightStart.formatted) to \(request.nightEnd.formatted).
        When a direction was selected, follow its summary and treat its artStyle, characterGuide, and sceneGuide as locked. Keep those details consistent in every frame, including supporting props in lockedElements.
        Match the language of the user's idea in all descriptive text. Use the same script where applicable.
        \(modeRule(for: request.mode))
        Compose every frame for 16:9. \(PromptComposer.macOSSafeAreaRule) Describe scene-specific negative space in safeAreaRule.
        Do not include file paths, reference assets, provider settings, credentials, endpoints, or promptOverride fields.
        """
        let content = try await completeJSON(
            systemPrompt: systemPrompt,
            brief: CreativeBrief(idea: request.idea, direction: request.direction)
        )
        guard let storyboard = try? JSONDecoder().decode(StoryboardResponse.self, from: content),
              storyboard.schemaVersion == DynamicStoryCore.supportedRecipeSchemaVersion,
              storyboard.mode == request.mode,
              (minimumFrames...1440).contains(storyboard.keyframes.count),
              !request.requiresExactFrameCount || storyboard.keyframes.count == request.frameCount,
              !normalizedText(storyboard.title).isEmpty,
              !normalizedText(storyboard.styleBible.artStyle).isEmpty,
              !normalizedText(storyboard.styleBible.safeAreaRule).isEmpty else {
            throw ProviderError.invalidResponse("Storyboard fields, mode, or frame count do not match the request.")
        }

        let keyframes = storyboard.keyframes.sorted { $0.time < $1.time }.enumerated().map { index, frame in
            let defaultReference: ReferenceStrategy = request.mode == .comic && index > 0 ? .anchorAndPrevious : .anchor
            return KeyframeSpec(
                id: frame.id,
                time: frame.time,
                light: frame.light,
                action: frame.action,
                reference: request.direction == nil ? frame.reference ?? defaultReference : defaultReference
            )
        }
        var styleBible = storyboard.styleBible
        if let direction = request.direction {
            styleBible.artStyle = direction.artStyle
            styleBible.characterGuide = direction.characterGuide
            styleBible.sceneGuide = direction.sceneGuide
        }
        let recipe = Recipe(
            title: storyboard.title,
            mode: request.mode,
            schedule: ScheduleConfig(
                nightRange: TimeRange(start: request.nightStart, end: request.nightEnd),
                targetFrameCount: request.mode == .lighting ? max(24, keyframes.count) : keyframes.count,
                lightAppearanceFrame: TimeOfDay(minutesSinceMidnight: 810),
                darkAppearanceFrame: request.nightStart
            ),
            canvas: CanvasConfig(anchorStrategy: request.mode == .comic ? .anchorAndPrevious : .anchor),
            styleBible: styleBible,
            providers: nil,
            keyframes: keyframes
        )
        guard RecipeValidator.validate(recipe).isValid,
              Set(keyframes.map { $0.id.lowercased() }).count == keyframes.count,
              keyframes.allSatisfy({ !normalizedText($0.light).isEmpty || !normalizedText($0.action).isEmpty }) else {
            throw ProviderError.invalidResponse("Storyboard has invalid or duplicated frame IDs, times, or descriptions.")
        }
        return recipe
    }

    private func completeJSON(systemPrompt: String, brief: CreativeBrief) async throws -> Data {
        let urlString = "\(baseURL)/chat/completions"
        guard let url = URL(string: urlString) else {
            throw ProviderError.invalidEndpoint(urlString)
        }
        let userMessage = String(decoding: try JSONEncoder().encode(brief), as: UTF8.self)
        let payload: [String: Any] = [
            "model": model,
            "temperature": 0.4,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage],
            ],
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let resp = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            let rawText = String(data: resp.body, encoding: .utf8) ?? "<binary error>"
            let safeText = SecretRedactor.redact(String(rawText.prefix(500)), secrets: [apiKey])
            throw ProviderError.httpError(
                statusCode: resp.statusCode,
                message: safeText,
                hint: "Check storyteller baseURL, model, and API key via `dsw auth status`."
            )
        }

        guard let root = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ProviderError.invalidResponse("Missing choices[0].message.content in storyteller response.")
        }

        return Data(stripMarkdownFence(content).utf8)
    }

    private func modeRule(for mode: WallpaperMode) -> String {
        switch mode {
        case .lighting:
            return "Keep the camera and scene geometry fixed. Change only illumination, atmosphere, sky, and shadows through the day."
        case .comic:
            return "Tell a continuous story through separate poses and actions while keeping character design, setting geometry, and camera framing consistent."
        }
    }

    private func stripMarkdownFence(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if text.hasSuffix("```") {
                text = String(text.dropLast(3))
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct CreativeBrief: Encodable {
    let idea: String
    let direction: CreativeDirection?
}

private struct DirectionsResponse: Decodable {
    let directions: [CreativeDirection]
}

/// Read creative content only. File references, provider settings, and prompt overrides belong to the local project.
private struct StoryboardResponse: Decodable {
    struct Frame: Decodable {
        let id: String
        let time: TimeOfDay
        let light: String
        let action: String
        let reference: ReferenceStrategy?
    }

    let schemaVersion: Int
    let mode: WallpaperMode
    let title: String
    let styleBible: StyleBible
    let keyframes: [Frame]
}

private extension CreativeDirection {
    var hasCompleteText: Bool {
        [title, summary, artStyle, characterGuide, sceneGuide].allSatisfy { !normalizedText($0).isEmpty }
    }
}

private func normalizedText(_ text: String) -> String {
    let normalized = text.precomposedStringWithCompatibilityMapping.lowercased()
    return String(normalized.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
}
