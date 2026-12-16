import CryptoKit
import Foundation

public enum ServiceEndpoint {
    /// Accept only a plain service address. Credentials never belong in a URL or diagnostic.
    public static func validated(_ baseURL: String) throws -> URL {
        let input = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: input, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !input.contains("%"), !input.contains("\\"),
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw ProviderError.invalidEndpoint("Use HTTPS (HTTP only on loopback) without credentials, query, or fragment.")
        }
        parts.scheme = scheme
        parts.host = host
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard let url = parts.url else { throw ProviderError.invalidEndpoint("Check the service address.") }
        return url
    }
}

/// Pairs a caller-selected service with its credentials. Never pass an address from a recipe.
/// Only the two official image endpoints reuse pre-v0.9 Keychain entries.
public struct EndpointCredentials: Sendable {
    public let account: CredentialAccount
    public let baseURL: String
    private let direct: CredentialResolver
    private let reuse: CredentialResolver?
    private let reusedAccount: CredentialAccount?

    public init(
        account: CredentialAccount,
        baseURL: String,
        allowExplicitEnvironment: Bool = false,
        store: any CredentialStore = KeychainCredentialStore(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws {
        let address = try ServiceEndpoint.validated(baseURL).absoluteString
        self.account = account
        self.baseURL = address

        let officialImage = (account == .gemini && address == GeminiImageProvider.defaultBaseURL)
            || (account == .openai && address == OpenAIImageProvider.defaultBaseURL)
        let scope = SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
        let boundStore = officialImage ? store : store.scoped(to: scope)
        let variables: [String]
        if officialImage || (account == .storyteller && allowExplicitEnvironment) {
            variables = account.environmentVariables
        } else if allowExplicitEnvironment {
            // Private gateways must opt into their own key. Never send a vendor key by default.
            variables = CredentialAccount.customImage.environmentVariables
        } else {
            variables = []
        }
        direct = CredentialResolver(store: boundStore, environment: environment, variableNames: variables)

        if account == .storyteller && address == StorytellerConfig().baseURL {
            reusedAccount = .gemini
        } else if account == .storyteller && address == OpenAIImageProvider.defaultBaseURL {
            reusedAccount = .openai
        } else {
            reusedAccount = nil
        }
        reuse = reusedAccount == nil ? nil : CredentialResolver(store: store, environment: environment)
    }

    public func status() -> CredentialStatus {
        let status = direct.status(for: account)
        if !status.configured, let reuse, let reusedAccount {
            let shared = reuse.status(for: reusedAccount)
            if shared.configured {
                return CredentialStatus(account: account, configured: true, source: shared.source,
                                        environmentVariable: shared.environmentVariable, reusedAccount: reusedAccount)
            }
        }
        return status
    }

    public func resolve() throws -> String {
        do {
            return try direct.resolve(for: account)
        } catch CredentialError.missingCredential {
            if let reuse, let reusedAccount { return try reuse.resolve(for: reusedAccount) }
            throw CredentialError.missingCredential(account)
        }
    }

    public var hasStoredSecret: Bool { direct.store.containsSecret(for: account) }

    /// Saving checks this endpoint's own Keychain entry even when the active credential
    /// comes from an environment variable. Never fall back if that entry is unavailable.
    public func verify(
        storedOnly: Bool = false,
        transport: any HTTPTransport = URLSessionHTTPTransport(timeoutInterval: 15)
    ) async -> CredentialVerificationResult {
        guard let secret = try? (storedOnly ? getSecret() : resolve()) else {
            return CredentialVerificationResult(account: account, state: .unconfigured, message: "No key available for verification.")
        }
        return await CredentialValidator.verify(account: account, apiKey: secret, baseURLOverride: baseURL, transport: transport)
    }

    public func getSecret() throws -> String? { try direct.store.getSecret(for: account) }
    public func setSecret(_ secret: String) throws { try direct.store.setSecret(secret, for: account) }
    public func deleteSecret() throws { try direct.store.deleteSecret(for: account) }
}
