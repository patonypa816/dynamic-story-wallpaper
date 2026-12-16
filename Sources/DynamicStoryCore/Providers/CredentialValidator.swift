import Foundation

public enum CredentialVerificationState: String, Sendable, Hashable, Codable {
    case valid
    case invalid
    case rateLimited = "rate_limited"
    case unconfirmed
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

        let defaultBaseURL: String
        switch account {
        case .gemini: defaultBaseURL = GeminiImageProvider.defaultBaseURL
        case .storyteller: defaultBaseURL = StorytellerConfig().baseURL
        case .openai: defaultBaseURL = OpenAIImageProvider.defaultBaseURL
        case .customImage: defaultBaseURL = ""
        }
        guard let base = try? ServiceEndpoint.validated(baseURLOverride ?? defaultBaseURL) else {
            return CredentialVerificationResult(
                account: account, state: .invalid, message: "Invalid API endpoint URL."
            )
        }
        let url = account == .gemini
            ? base.appendingPathComponent("v1beta/models").appending(queryItems: [URLQueryItem(name: "pageSize", value: "200")])
            : base.appendingPathComponent("models")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if account == .gemini {
            request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        } else {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }

        let started = Date()
        do {
            let response = try await transport.sendWithoutErrorDetails(request)
            let latency = Int(Date().timeIntervalSince(started) * 1000.0)

            switch response.statusCode {
            case 200..<300:
                guard let list = modelList(from: response.body) else {
                    return CredentialVerificationResult(
                        account: account, state: .unconfirmed, httpStatusCode: response.statusCode,
                        latencyMs: latency, message: "No recognizable model list. Check the API address and model listing support."
                    )
                }
                let models = parseAvailableModels(in: list, account: account).filter {
                    !$0.id.contains(trimmedKey) && !($0.displayName?.contains(trimmedKey) ?? false)
                }
                let countNote = models.isEmpty ? "no matching models" : "\(models.count) models"
                return CredentialVerificationResult(
                    account: account,
                    state: .valid,
                    httpStatusCode: response.statusCode,
                    latencyMs: latency,
                    message: "Model list received (\(latency) ms, \(countNote)). Generation access was not tested.",
                    availableModels: models
                )
            case 429:
                return CredentialVerificationResult(
                    account: account,
                    state: .rateLimited,
                    httpStatusCode: 429,
                    latencyMs: latency,
                    message: "Rate limited (HTTP 429). Key not verified. Try again later."
                )
            case 400, 401, 403:
                return CredentialVerificationResult(
                    account: account,
                    state: .invalid,
                    httpStatusCode: response.statusCode,
                    latencyMs: latency,
                    message: "Authentication rejected (HTTP \(response.statusCode)). Check that the API key is complete and enabled."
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
            let safeMsg = error.localizedDescription
            return CredentialVerificationResult(
                account: account,
                state: .networkError,
                message: "Network request failed: \(safeMsg)"
            )
        }
    }

    // MARK: - Model Discovery Parser

    public static func parseAvailableModels(from data: Data, account: CredentialAccount) -> [ProviderModelOption] {
        guard let list = modelList(from: data) else { return [] }
        return parseAvailableModels(in: list, account: account)
    }

    /// Some gateways accept a valid request but expose no models for this account.
    /// Keep explicit empty lists distinct from HTML sign-in pages and JSON error envelopes.
    private static func modelList(from data: Data) -> [String: Any]? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["error"] == nil || json["error"] is NSNull else { return nil }
        for (field, id) in [("models", "name"), ("data", "id")] {
            guard let items = json[field] as? [[String: Any]] else { continue }
            if items.isEmpty || items.contains(where: { !normalizeModelID($0[id] as? String ?? "").isEmpty }) {
                return json
            }
        }
        return nil
    }

    private static func parseAvailableModels(in json: [String: Any], account: CredentialAccount) -> [ProviderModelOption] {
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

// A transport error may contain a URL, signed query, request body or response excerpt.
// Preserve cancellation and the network error category without exporting its userInfo.
extension HTTPTransport {
    func sendWithoutErrorDetails(_ request: URLRequest) async throws -> HTTPResponseData {
        do {
            return try await send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            throw URLError(error.code)
        } catch {
            throw URLError(.unknown)
        }
    }

    func sendProviderRequest(_ request: URLRequest) async throws -> HTTPResponseData {
        let response = try await sendWithoutErrorDetails(request)
        guard (200..<300).contains(response.statusCode) else {
            // Never print a provider's arbitrary message. Translate only recognized categories.
            let body = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
            let error = body?["error"] as? [String: Any]
            let reason = (error?["code"] as? String) ?? (error?["status"] as? String) ?? (error?["type"] as? String)
            let hint: String
            switch reason?.lowercased() {
            case "content_policy_violation", "moderation_blocked", "safety":
                hint = "Content policy blocked this request. Review the prompt and reference images."
            case "insufficient_quota", "resource_exhausted":
                hint = "Check the provider's quota and usage limits."
            case "model_not_found":
                hint = "Check the model ID and whether this account can use it."
            default:
                switch response.statusCode {
                case 300..<400: hint = "Redirect refused. Configure the final service address."
                case 400, 422: hint = "Check the model, API format and request parameters."
                case 401, 403: hint = "Check the API key for this service and its model permissions."
                case 404: hint = "Check the service address and model ID."
                case 413: hint = "Reduce the size or number of reference images."
                case 429: hint = "Check your quota or wait before retrying."
                case 500..<600: hint = "Service error. Check the provider status before retrying."
                default: hint = "Check the service address and model settings."
                }
            }
            throw ProviderError.httpError(statusCode: response.statusCode, message: "Response details [REDACTED]", hint: hint)
        }
        return response
    }
}
