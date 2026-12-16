import DynamicStoryCore
import Foundation

struct CLIErrorPayload: Codable, Sendable {
    let code: String
    let message: String
    let hint: String?
}

struct CLIEnvelope<Payload: Encodable & Sendable>: Encodable, Sendable {
    let ok: Bool
    let command: String
    let data: Payload?
    let error: CLIErrorPayload?
}

struct EmptyPayload: Codable, Sendable {}

struct CLIFailure: Error, Sendable {
    let code: String
    let message: String
    let hint: String?
    let exitCode: Int32

    init(code: String, message: String, hint: String? = nil, exitCode: Int32 = 1) {
        self.code = code
        self.message = message
        self.hint = hint
        self.exitCode = exitCode
    }
}

enum CLIOutput {
    static func emitSuccess<T: Encodable & Sendable>(
        command: String,
        payload: T,
        asJSON: Bool,
        humanText: () -> String
    ) {
        if asJSON {
            let envelope = CLIEnvelope(ok: true, command: command, data: payload, error: nil)
            printJSON(envelope)
        } else {
            print(humanText())
        }
    }

    static func emitError(command: String, failure: CLIFailure, asJSON: Bool) -> Never {
        if asJSON {
            let envelope = CLIEnvelope<EmptyPayload>(
                ok: false,
                command: command,
                data: nil,
                error: CLIErrorPayload(code: failure.code, message: failure.message, hint: failure.hint)
            )
            printJSON(envelope)
        } else {
            fputs("Error [\(failure.code)]: \(failure.message)\n", stderr)
            if let hint = failure.hint, !hint.isEmpty {
                fputs("Hint: \(hint)\n", stderr)
            }
        }
        exit(failure.exitCode)
    }

    static func classifyError(_ error: Error) -> CLIFailure {
        if let failure = error as? CLIFailure {
            return failure
        }
        if let credErr = error as? CredentialError {
            return CLIFailure(
                code: "CREDENTIAL_ERROR",
                message: credErr.localizedDescription,
                hint: "Save your key with `dsw auth set <account> [--base-url <url>]` for this endpoint. Re-save legacy storyteller and gateway keys."
            )
        }
        if let heicErr = error as? HEICError {
            switch heicErr {
            case .invalidRecipe:
                return CLIFailure(
                    code: "INVALID_RECIPE",
                    message: heicErr.localizedDescription,
                    hint: "Run `dsw validate <project-dir> --json` to inspect every schema issue."
                )
            case .qaFailed(let report):
                let hint = report.needsAutoAlignCount > 0 && report.rejectedCount == 0 && report.missingCount == 0
                    ? "Re-run with `--auto-align` to automatically repair small rigid shifts."
                    : "Run `dsw qa <project-dir> --json` to identify frames. Replace missing or rejected images, or fit mixed sizes in the app."
                return CLIFailure(code: "QA_FAILED", message: heicErr.localizedDescription, hint: hint)
            default:
                return CLIFailure(code: "HEIC_ERROR", message: heicErr.localizedDescription)
            }
        }
        if let provErr = error as? ProviderError {
            return CLIFailure(code: "PROVIDER_ERROR", message: provErr.localizedDescription)
        }
        if let wsErr = error as? WorkspaceError {
            return CLIFailure(code: "WORKSPACE_ERROR", message: wsErr.localizedDescription)
        }
        return CLIFailure(code: "UNEXPECTED_ERROR", message: error.localizedDescription)
    }

    static func printJSON<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(value), let str = String(data: data, encoding: .utf8) {
            print(str)
        } else {
            print("{\"ok\":false,\"error\":{\"code\":\"ENCODING_ERROR\",\"message\":\"Failed to encode JSON output.\"}}")
        }
    }
}
