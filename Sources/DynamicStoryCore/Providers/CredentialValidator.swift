import Foundation

public enum CredentialVerificationState: String, Sendable, Hashable, Codable {
    case valid
    case invalid
    case networkError = "network_error"
    case unconfigured
}

public struct CredentialVerificationResult: Sendable, Hashable, Codable {
    public let account: CredentialAccount
    public let state: CredentialVerificationState
    public let httpStatusCode: Int?
    public let latencyMs: Int?
    public let message: String

    public init(
        account: CredentialAccount,
        state: CredentialVerificationState,
        httpStatusCode: Int? = nil,
        latencyMs: Int? = nil,
        message: String
    ) {
        self.account = account
        self.state = state
        self.httpStatusCode = httpStatusCode
        self.latencyMs = latencyMs
        self.message = message
    }
}

/// Performs lightweight, zero-token / zero-image-cost read-only endpoint checks to verify API keys.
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
            endpointURL = URL(string: "\(base)/v1beta/models?pageSize=1")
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
                return CredentialVerificationResult(
                    account: account,
                    state: .valid,
                    httpStatusCode: response.statusCode,
                    latencyMs: latency,
                    message: "Connected and verified (\(latency) ms)."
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
}
