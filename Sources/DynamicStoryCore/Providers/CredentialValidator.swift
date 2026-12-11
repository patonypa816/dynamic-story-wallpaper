import Foundation

public enum CredentialVerificationState: String, Sendable, Hashable, Codable {
    case valid
    case invalid
    case networkError = "network_error"
    case unconfigured
}

public struct ProviderModelOption: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let displayName: String?
    public let isImageCapable: Bool

    public init(id: String, displayName: String? = nil, isImageCapable: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.isImageCapable = isImageCapable
    }

    public var menuLabel: String {
        if let displayName, !displayName.isEmpty,
           displayName.caseInsensitiveCompare(id) != .orderedSame {
            return "\(displayName) (\(id))"
        }
        return id
    }
}

public struct CredentialVerificationResult: Sendable, Hashable, Codable {
    public let account: CredentialAccount
    public let state: CredentialVerificationState
    public let httpStatusCode: Int?
    public let latencyMs: Int?
    public let message: String
    public let availableModels: [ProviderModelOption]

    public init(
        account: CredentialAccount,
        state: CredentialVerificationState,
        httpStatusCode: Int? = nil,
        latencyMs: Int? = nil,
        message: String,
        availableModels: [ProviderModelOption] = []
    ) {
        self.account = account
        self.state = state
        self.httpStatusCode = httpStatusCode
        self.latencyMs = latencyMs
        self.message = message
        self.availableModels = availableModels
    }
}

/// Performs lightweight, zero-token / zero-image-cost read-only endpoint checks to verify API keys
/// and simultaneously discovers available models exposed by the configured provider endpoint.
public enum CredentialValidator {
    public static func verify(
        account: CredentialAccount,
        apiKey: String,
        baseURLOverride: String? = nil,
        transport: any HTTPTransport = URLSessionHTTPTransport(timeoutInterval: 15)
    ) async -> CredentialVerificationResult {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return CredentialVerificationResult(
                account: account,
                state: .unconfigured,
                message: "No API key configured."
            )
        }

        let endpointURL: URL?
        var headers: [String: String] = [:]

        switch account {
        case .gemini:
            let base = (baseURLOverride ?? GeminiImageProvider.defaultBaseURL)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            endpointURL = URL(string: "\(base)/v1beta/models?pageSize=200")
            headers["x-goog-api-key"] = trimmedKey

        case .storyteller:
            let base = (baseURLOverride ?? "https://generativelanguage.googleapis.com/v1beta/openai")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            endpointURL = URL(string: "\(base)/models")
            headers["Authorization"] = "Bearer \(trimmedKey)"

        case .openai:
            let base = (baseURLOverride ?? "https://api.openai.com/v1")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            endpointURL = URL(string: "\(base)/models")
            headers["Authorization"] = "Bearer \(trimmedKey)"

        case .customImage:
            guard let customBase = baseURLOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !customBase.isEmpty else {
                return CredentialVerificationResult(
                    account: account,
                    state: .invalid,
                    message: "Please configure a custom API Base URL first."
                )
            }
            let base = customBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            endpointURL = URL(string: "\(base)/models")
            headers["Authorization"] = "Bearer \(trimmedKey)"
        }

        guard let url = endpointURL else {
            return CredentialVerificationResult(
                account: account,
                state: .invalid,
                message: "Invalid API endpoint URL."
            )
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }

        let started = Date()
        do {
            let response = try await transport.send(request)
            let latency = Int(Date().timeIntervalSince(started) * 1000.0)

            switch response.statusCode {
            case 200..<300:
                let models = parseAvailableModels(from: response.body, account: account)
                let countNote = models.isEmpty ? "" : ", \(models.count) models"
                return CredentialVerificationResult(
                    account: account,
                    state: .valid,
                    httpStatusCode: response.statusCode,
                    latencyMs: latency,
                    message: "Connected and verified (\(latency) ms\(countNote)).",
                    availableModels: models
                )
            case 429:
                return CredentialVerificationResult(
                    account: account,
                    state: .valid,
                    httpStatusCode: 429,
                    latencyMs: latency,
                    message: "Key recognized, but currently rate-limited (HTTP 429)."
                )
            case 400, 401, 403:
                let raw = String(data: response.body, encoding: .utf8) ?? ""
                let safe = SecretRedactor.redact(String(raw.prefix(240)), secrets: [trimmedKey])
                let detail = safe.isEmpty ? "HTTP \(response.statusCode)" : "HTTP \(response.statusCode)"
                return CredentialVerificationResult(
                    account: account,
                    state: .invalid,
                    httpStatusCode: response.statusCode,
                    latencyMs: latency,
                    message: "Authentication rejected (\(detail)). Check that the API key is complete and enabled."
                )
            default:
                return CredentialVerificationResult(
                    account: account,
                    state: .networkError,
                    httpStatusCode: response.statusCode,
                    latencyMs: latency,
                    message: "Unexpected endpoint response (HTTP \(response.statusCode))."
                )
            }
        } catch {
            let safeMsg = SecretRedactor.redact(error.localizedDescription, secrets: [trimmedKey])
            return CredentialVerificationResult(
                account: account,
                state: .networkError,
                message: "Network request failed: \(safeMsg)"
            )
        }
    }

    // MARK: - Model Discovery Parser

    public static func parseAvailableModels(from data: Data, account: CredentialAccount) -> [ProviderModelOption] {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var rawOptions: [ProviderModelOption] = []
        var seen: Set<String> = []

        func appendOption(rawID: String, displayName: String?, methods: [String] = []) {
            let normalizedID = normalizeModelID(rawID)
            guard !normalizedID.isEmpty, seen.insert(normalizedID).inserted else { return }
            let imageCapable = isLikelyImageModel(id: normalizedID, displayName: displayName, methods: methods)
            rawOptions.append(ProviderModelOption(
                id: normalizedID,
                displayName: displayName,
                isImageCapable: imageCapable
            ))
        }

        // Format A: Google Gemini native `/v1beta/models` -> { "models": [ { "name": "models/...", ... } ] }
        if let models = json["models"] as? [[String: Any]] {
            for item in models {
                guard let name = item["name"] as? String else { continue }
                let displayName = item["displayName"] as? String
                let methods = item["supportedGenerationMethods"] as? [String] ?? []
                // Exclude pure embedding / tuning / legacy non-generation models on Gemini
                let lower = name.lowercased()
                if lower.contains("embedding") || lower.contains("aqa") || lower.contains("bison") || lower.contains("gecko") {
                    continue
                }
                appendOption(rawID: name, displayName: displayName, methods: methods)
            }
        }

        // Format B: OpenAI / DeepSeek / Bailian / Ark / Ollama / NewAPI `/models` -> { "data": [ { "id": "..." } ] }
        if let items = json["data"] as? [[String: Any]] {
            for item in items {
                guard let id = item["id"] as? String else { continue }
                let displayName = item["display_name"] as? String ?? item["name"] as? String
                appendOption(rawID: id, displayName: displayName)
            }
        }

        guard !rawOptions.isEmpty else { return [] }

        switch account {
        case .storyteller:
            let filtered = rawOptions.filter { !isExcludedFromStoryteller($0.id) }
            let usable = filtered.isEmpty ? rawOptions : filtered
            return usable.sorted { lhs, rhs in
                let lScore = storytellerRank(lhs.id)
                let rScore = storytellerRank(rhs.id)
                if lScore != rScore { return lScore < rScore }
                return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
            }

        case .gemini, .openai, .customImage:
            return rawOptions.sorted { lhs, rhs in
                if lhs.isImageCapable != rhs.isImageCapable {
                    return lhs.isImageCapable && !rhs.isImageCapable
                }
                let lScore = imageModelRank(lhs.id)
                let rScore = imageModelRank(rhs.id)
                if lScore != rScore { return lScore < rScore }
                return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
            }
        }
    }

    private static func normalizeModelID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("models/") {
            return String(trimmed.dropFirst("models/".count))
        }
        return trimmed
    }

    private static func isLikelyImageModel(id: String, displayName: String?, methods: [String]) -> Bool {
        let combined = "\(id) \(displayName ?? "")".lowercased()
        let imageTokens = [
            "nano-banana", "image", "imagen", "dall-e", "gpt-image",
            "flux", "wanx", "seedream", "cogview", "kolors", "ideogram",
            "midjourney", "recraft", "sdxl", "sd3", "stable-diffusion", "qwen-image",
        ]
        if imageTokens.contains(where: { combined.contains($0) }) {
            return true
        }
        if methods.contains("predict") && combined.contains("img") {
            return true
        }
        return false
    }

    private static func isExcludedFromStoryteller(_ id: String) -> Bool {
        let lower = id.lowercased()
        let excluded = [
            "embedding", "embed-", "text-embedding", "moderation",
            "whisper", "tts", "transcribe", "audio-only", "realtime",
            "dall-e", "gpt-image", "imagen", "nano-banana", "image-preview",
            "-image", "veo", "lyria", "flux", "wanx", "seedream", "cogview",
        ]
        return excluded.contains(where: { lower.contains($0) })
    }

    private static func storytellerRank(_ id: String) -> Int {
        let lower = id.lowercased()
        if lower == "gemini-4-hydrogen" || lower == "gemini-2.5-pro" || lower == "gemini-2.5-flash" { return 0 }
        if lower.hasPrefix("gemini-4") || lower.hasPrefix("gemini-3") || lower.hasPrefix("gemini-2.5") { return 1 }
        if lower.hasPrefix("gpt-5") || lower.hasPrefix("gpt-4.1") || lower.hasPrefix("gpt-4o") || lower.hasPrefix("o3") || lower.hasPrefix("o4") { return 1 }
        if lower.hasPrefix("deepseek-chat") || lower.hasPrefix("deepseek-reasoner") { return 1 }
        if lower.hasPrefix("qwen-plus") || lower.hasPrefix("qwen-max") || lower.hasPrefix("doubao") { return 1 }
        if lower.contains("flash") || lower.contains("pro") || lower.contains("chat") { return 2 }
        return 3
    }

    private static func imageModelRank(_ id: String) -> Int {
        let lower = id.lowercased()
        if lower.contains("nano-banana") { return 0 }
        if lower.contains("gpt-image") { return 0 }
        if lower.contains("gemini") && lower.contains("image") { return 1 }
        if lower.contains("imagen") || lower.contains("flux") || lower.contains("seedream") { return 2 }
        if lower.contains("dall-e") || lower.contains("wanx") || lower.contains("qwen-image") { return 3 }
        return 4
    }
}
