import Foundation
import Security

public enum CredentialAccount: String, Sendable, Hashable, Codable, CaseIterable {
    case gemini
    case storyteller
    case openai
    case customImage = "custom_image"

    public var environmentVariables: [String] {
        switch self {
        case .gemini:
            return ["GEMINI_API_KEY", "GOOGLE_API_KEY"]
        case .storyteller:
            return ["DSW_STORYTELLER_API_KEY"]
        case .openai:
            return ["OPENAI_API_KEY"]
        case .customImage:
            return ["DSW_CUSTOM_IMAGE_API_KEY"]
        }
    }

    public var displayName: String {
        switch self {
        case .gemini: return "Gemini Image API"
        case .storyteller: return "Storyteller LLM (OpenAI-Compatible)"
        case .openai: return "OpenAI Images API"
        case .customImage: return "Custom Image API (OpenAI-Compatible)"
        }
    }
}

public enum CredentialSource: String, Sendable, Hashable, Codable {
    case environment
    case keychain
    case none
}

/// Non-sensitive credential diagnostic status (never contains raw secret values).
public struct CredentialStatus: Sendable, Hashable, Codable {
    public let account: CredentialAccount
    public let configured: Bool
    public let source: CredentialSource
    public let environmentVariable: String?
    public let reusedAccount: CredentialAccount?

    public init(
        account: CredentialAccount,
        configured: Bool,
        source: CredentialSource,
        environmentVariable: String? = nil,
        reusedAccount: CredentialAccount? = nil
    ) {
        self.account = account
        self.configured = configured
        self.source = source
        self.environmentVariable = environmentVariable
        self.reusedAccount = reusedAccount
    }
}

public enum CredentialError: Error, LocalizedError, Sendable {
    case missingCredential(CredentialAccount)
    case emptyValue
    case keychainFailure(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .missingCredential(let account):
            return "API key for '\(account.rawValue)' is not configured in macOS Keychain or environment."
        case .emptyValue:
            return "API key cannot be empty."
        case .keychainFailure(let status):
            return "macOS Keychain operation failed (OSStatus \(status))."
        }
    }
}

public protocol CredentialStore: Sendable {
    func scoped(to identifier: String) -> any CredentialStore
    func containsSecret(for account: CredentialAccount) -> Bool
    func setSecret(_ secret: String, for account: CredentialAccount) throws
    func getSecret(for account: CredentialAccount) throws -> String?
    func deleteSecret(for account: CredentialAccount) throws
}

extension CredentialStore {
    public func containsSecret(for account: CredentialAccount) -> Bool {
        (try? getSecret(for: account))?.isEmpty == false
    }
}

/// Shared classic Login Keychain store used by both the unsandboxed SwiftUI app and `dsw` CLI.
public struct KeychainCredentialStore: CredentialStore {
    public static let defaultService = "io.github.dynamic-story-wallpaper.credentials"

    public let service: String

    public init(service: String = KeychainCredentialStore.defaultService) {
        self.service = service
    }

    public func scoped(to identifier: String) -> any CredentialStore {
        KeychainCredentialStore(service: service + "." + identifier)
    }

    /// Presence checks for offline launch and Settings must never request the password bytes.
    public func containsSecret(for account: CredentialAccount) -> Bool {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account.rawValue,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    public func setSecret(_ secret: String, for account: CredentialAccount) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CredentialError.emptyValue
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw CredentialError.emptyValue
        }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account.rawValue,
        ]

        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: data,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw CredentialError.keychainFailure(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData] = data
        addQuery[kSecAttrLabel] = "Dynamic Story Wallpaper (\(account.rawValue))"
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CredentialError.keychainFailure(addStatus)
        }
    }

    public func getSecret(for account: CredentialAccount) throws -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account.rawValue,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw CredentialError.keychainFailure(status)
        }
        guard let data = result as? Data, let secret = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func deleteSecret(for account: CredentialAccount) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account.rawValue,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialError.keychainFailure(status)
        }
    }
}

/// Thread-safe in-memory store for isolated unit tests.
public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CredentialAccount: String] = [:]
    private var scopes: [String: InMemoryCredentialStore] = [:]

    public func scoped(to identifier: String) -> any CredentialStore {
        lock.withLock {
            if let existing = scopes[identifier] { return existing }
            let scoped = InMemoryCredentialStore()
            scopes[identifier] = scoped
            return scoped
        }
    }

    public init(initial: [CredentialAccount: String] = [:]) {
        self.storage = initial
    }

    public func setSecret(_ secret: String, for account: CredentialAccount) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CredentialError.emptyValue }
        lock.withLock { storage[account] = trimmed }
    }

    public func getSecret(for account: CredentialAccount) throws -> String? {
        lock.withLock { storage[account] }
    }

    public func deleteSecret(for account: CredentialAccount) throws {
        lock.withLock { _ = storage.removeValue(forKey: account) }
    }
}

/// Resolves credentials from environment fallback first, then shared macOS Keychain.
public struct CredentialResolver: Sendable {
    public let store: any CredentialStore
    public let environment: [String: String]
    private let variableNames: [String]?

    public init(
        store: any CredentialStore = KeychainCredentialStore(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        variableNames: [String]? = nil
    ) {
        self.store = store
        self.environment = environment
        self.variableNames = variableNames
    }

    public func resolve(for account: CredentialAccount) throws -> String {
        for envName in variableNames ?? account.environmentVariables {
            if let value = environment[envName]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }
        if let stored = try store.getSecret(for: account), !stored.isEmpty {
            return stored
        }
        throw CredentialError.missingCredential(account)
    }

    public func status(for account: CredentialAccount) -> CredentialStatus {
        for envName in variableNames ?? account.environmentVariables {
            if let value = environment[envName]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return CredentialStatus(
                    account: account,
                    configured: true,
                    source: .environment,
                    environmentVariable: envName
                )
            }
        }
        if store.containsSecret(for: account) {
            return CredentialStatus(account: account, configured: true, source: .keychain)
        }
        return CredentialStatus(account: account, configured: false, source: .none)
    }

    public func allStatuses() -> [CredentialStatus] {
        CredentialAccount.allCases.map { status(for: $0) }
    }
}

public enum SecretRedactor {
    public static func redact(_ text: String, secrets: [String]) -> String {
        var result = text
        for secret in secrets where !secret.isEmpty {
            result = result.replacingOccurrences(of: secret, with: "[REDACTED]")
        }
        return result
    }
}
