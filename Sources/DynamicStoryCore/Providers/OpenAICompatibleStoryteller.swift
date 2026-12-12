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

    public func generateRecipeDraft(_ request: StoryboardRequest) async throws -> Recipe {
        let urlString = "\(baseURL)/chat/completions"
        guard let url = URL(string: urlString) else {
            throw ProviderError.invalidEndpoint(urlString)
        }

        let systemPrompt = """
        You are a storyboard director for macOS 24-hour dynamic wallpapers (`dynamic-story-wallpaper`).
        Output ONLY a valid JSON object matching Recipe schema v1 with NO markdown fences and NO commentary.
        Required fields:
        - schemaVersion: 1
        - title: concise project title
        - mode: "\(request.mode.rawValue)"
        - schedule: { nightRange: { start: "\(request.nightStart.formatted)", end: "\(request.nightEnd.formatted)" }, targetFrameCount: \(request.mode == .comic ? request.frameCount : 24), lightAppearanceFrame: "13:30", darkAppearanceFrame: "\(request.nightStart.formatted)" }
        - canvas: { aspectRatio: "16:9", safeAreaPreset: "macos-standard", anchorStrategy: "\(request.mode == .comic ? "anchor_and_previous" : "anchor")", imageSize: "2K" }
        - styleBible: { artStyle, lockedElements (array of strings), safeAreaRule }
        - keyframes: exactly \(request.frameCount) objects, each with unique ASCII id ("k01", "k02", ...), unique HH:MM time sorted chronologically from earliest to latest, light, action, and reference ("anchor" or "anchor+prev").
        Language rule: Match the language of the user's idea for title, artStyle, lockedElements, safeAreaRule, light, and action (e.g., if the user writes in Simplified Chinese, write all descriptive text in natural Simplified Chinese).
        Every keyframe MUST keep key subjects within the central safe area (avoid top 10% menu bar, bottom 12% Dock, and outer 5% left/right 16:10 crop zone).
        """

        let payload: [String: Any] = [
            "model": model,
            "temperature": 0.4,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": "Create a \(request.mode.rawValue) 24-hour dynamic wallpaper recipe for: \(request.idea)"],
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

        guard let root = try JSONSerialization.jsonObject(with: resp.body) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ProviderError.invalidResponse("Missing choices[0].message.content in storyteller response.")
        }

        let cleanedJSON = stripMarkdownFence(content)
        guard let jsonData = cleanedJSON.data(using: .utf8) else {
            throw ProviderError.invalidResponse("Storyteller output is not valid UTF-8.")
        }

        let recipe = try JSONDecoder().decode(Recipe.self, from: jsonData)
        return recipe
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
