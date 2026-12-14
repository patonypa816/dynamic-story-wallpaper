import Darwin
import DynamicStoryCore
import Foundation

struct ParsedArgs {
    let positionals: [String]
    let flags: Set<String>
    let options: [String: String]

    var asJSON: Bool { flags.contains("--json") }

    func option(_ names: String...) -> String? {
        for name in names {
            if let value = options[name] { return value }
        }
        return nil
    }

    func hasFlag(_ names: String...) -> Bool {
        names.contains { flags.contains($0) }
    }

    static func parse(_ raw: [String], valueOptions: Set<String>) throws -> ParsedArgs {
        var positionals: [String] = []
        var flags = Set<String>()
        var options: [String: String] = [:]

        var i = 0
        while i < raw.count {
            let token = raw[i]
            if valueOptions.contains(token) {
                guard i + 1 < raw.count else {
                    throw CLIFailure(
                        code: "MISSING_OPTION_VALUE",
                        message: "Option '\(token)' requires a value.",
                        hint: "Pass a value immediately after \(token)."
                    )
                }
                options[token] = raw[i + 1]
                i += 2
            } else if token.hasPrefix("-") {
                flags.insert(token)
                i += 1
            } else {
                positionals.append(token)
                i += 1
            }
        }
        return ParsedArgs(positionals: positionals, flags: flags, options: options)
    }
}

enum CommandRouter {
    static func dispatch(arguments: [String]) async {
        guard let subcommand = arguments.first else {
            printUsage()
            return
        }

        if subcommand == "--help" || subcommand == "-h" || subcommand == "help" {
            printUsage()
            return
        }

        if subcommand == "--version" || subcommand == "-v" || subcommand == "version" {
            let asJSON = arguments.contains("--json")
            struct VersionPayload: Codable, Sendable {
                let version: String
                let schemaVersion: Int
            }
            CLIOutput.emitSuccess(
                command: "version",
                payload: VersionPayload(
                    version: DynamicStoryCore.version,
                    schemaVersion: DynamicStoryCore.supportedRecipeSchemaVersion
                ),
                asJSON: asJSON
            ) {
                "dsw \(DynamicStoryCore.version) (schema v\(DynamicStoryCore.supportedRecipeSchemaVersion))"
            }
            return
        }

        let rest = Array(arguments.dropFirst())
        let wantsJSON = rest.contains("--json")

        do {
            switch subcommand {
            case "init":
                try runInit(rest)
            case "validate":
                try runValidate(rest)
            case "auth":
                try await runAuth(rest)
            case "storyboard":
                try await runStoryboard(rest)
            case "generate":
                try await runGenerate(rest)
            case "qa":
                try runQA(rest)
            case "preview":
                try runPreview(rest)
            case "pack":
                try runPack(rest)
            case "inspect":
                try runInspect(rest)
            case "export-recipe":
                try runExportRecipe(rest)
            default:
                throw CLIFailure(
                    code: "UNKNOWN_COMMAND",
                    message: "Unknown command '\(subcommand)'.",
                    hint: "Run `dsw --help` to see all available commands."
                )
            }
        } catch {
            CLIOutput.emitError(command: subcommand, failure: CLIOutput.classifyError(error), asJSON: wantsJSON)
        }
    }

    // MARK: - Subcommands

    private static func runInit(_ raw: [String]) throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: ["--mode", "--title", "--driver"])
        guard let dirPath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory path is required.",
                hint: "Usage: dsw init <project-dir> --mode <lighting|comic> [--driver <time|solar>] [--title <name>] [--json]"
            )
        }
        let modeRaw = parsed.option("--mode") ?? "lighting"
        guard let mode = WallpaperMode(rawValue: modeRaw) else {
            throw CLIFailure(
                code: "INVALID_MODE",
                message: "Unsupported mode '\(modeRaw)'.",
                hint: "Use --mode lighting or --mode comic."
            )
        }
        let driverRaw = parsed.option("--driver") ?? "time"
        guard let driver = ScheduleDriver(rawValue: driverRaw) else {
            throw CLIFailure(
                code: "INVALID_DRIVER",
                message: "Unsupported driver '\(driverRaw)'.",
                hint: "Use --driver time (24h h24) or --driver solar (local sunrise/sunset)."
            )
        }
        let dirURL = URL(fileURLWithPath: dirPath).standardizedFileURL
        let title = parsed.option("--title") ?? dirURL.lastPathComponent
        let ws = try ProjectWorkspace.initialize(
            at: dirURL,
            title: title,
            mode: mode,
            overwrite: parsed.hasFlag("--overwrite")
        )
        if driver != .time {
            var recipe = try ws.loadRecipe()
            recipe.schedule.driver = driver
            try ws.saveRecipe(recipe)
        }

        struct InitPayload: Codable, Sendable {
            let projectDirectory: String
            let recipePath: String
            let mode: WallpaperMode
            let driver: ScheduleDriver
            let title: String
        }
        CLIOutput.emitSuccess(
            command: "init",
            payload: InitPayload(
                projectDirectory: ws.rootURL.path,
                recipePath: ws.recipeURL.path,
                mode: mode,
                driver: driver,
                title: title
            ),
            asJSON: parsed.asJSON
        ) {
            "Initialized \(mode.rawValue) (\(driver.rawValue)) project '\(title)' at \(ws.rootURL.path)\nRecipe: \(ws.recipeURL.path)"
        }
    }

    private static func runValidate(_ raw: [String]) throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: [])
        guard let target = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory or project.json path is required.",
                hint: "Usage: dsw validate <project-dir|project.json> [--json]"
            )
        }
        let ws = try ProjectWorkspace.open(at: URL(fileURLWithPath: target))
        let recipe = try ws.loadRecipe()
        let report = RecipeValidator.validate(recipe, workspace: ws)

        if !report.isValid {
            if parsed.asJSON {
                let envelope = CLIEnvelope(
                    ok: false,
                    command: "validate",
                    data: report,
                    error: CLIErrorPayload(
                        code: "VALIDATION_FAILED",
                        message: "Recipe has \(report.issues.filter { $0.severity == .error }.count) error(s).",
                        hint: "Fix all error-level issues in project.json and re-run `dsw validate`."
                    )
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                if let data = try? encoder.encode(envelope), let str = String(data: data, encoding: .utf8) {
                    print(str)
                }
                exit(1)
            } else {
                for issue in report.issues {
                    fputs("[\(issue.severity.rawValue.uppercased())] \(issue.fieldPath): \(issue.message)\n", stderr)
                }
                exit(1)
            }
        }

        CLIOutput.emitSuccess(command: "validate", payload: report, asJSON: parsed.asJSON) {
            let warnCount = report.issues.filter { $0.severity == .warning }.count
            let frameInfo = report.existingFrameFiles.map { " (\($0)/\(report.keyframeCount) frame images present)" } ?? ""
            return "Valid recipe\(frameInfo). Warnings: \(warnCount)"
        }
    }

    private static func runAuth(_ raw: [String]) async throws {
        guard let action = raw.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Auth subcommand required: status | set | verify | delete.",
                hint: "Run `dsw auth status --json`, `dsw auth set gemini`, or `dsw auth verify gemini --json`."
            )
        }
        let rest = Array(raw.dropFirst())
        let parsed = try ParsedArgs.parse(rest, valueOptions: [])
        let store = KeychainCredentialStore()
        let resolver = CredentialResolver(store: store)

        switch action {
        case "status":
            struct AuthStatusPayload: Codable, Sendable {
                let keychainService: String
                let accounts: [CredentialStatus]
            }
            let statuses = resolver.allStatuses()
            CLIOutput.emitSuccess(
                command: "auth",
                payload: AuthStatusPayload(keychainService: store.service, accounts: statuses),
                asJSON: parsed.asJSON
            ) {
                statuses.map { st in
                    let src = st.configured
                        ? (st.environmentVariable.map { "env:\($0)" } ?? st.source.rawValue)
                        : "not configured"
                    return "\(st.account.rawValue): \(src)"
                }.joined(separator: "\n")
            }

        case "set":
            guard let accRaw = parsed.positionals.first, let account = CredentialAccount(rawValue: accRaw) else {
                throw CLIFailure(
                    code: "INVALID_ACCOUNT",
                    message: "Specify a valid account: gemini | storyteller | openai | custom_image.",
                    hint: "Example: dsw auth set gemini"
                )
            }
            let secret: String
            if parsed.hasFlag("--from-stdin") || isatty(STDIN_FILENO) == 0 {
                let data = FileHandle.standardInput.readDataToEndOfFile()
                secret = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            } else {
                guard let cStr = getpass("Enter API key for \(account.rawValue) (stored in macOS Keychain): ") else {
                    throw CredentialError.emptyValue
                }
                secret = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            try store.setSecret(secret, for: account)
            struct AuthSetPayload: Codable, Sendable {
                let account: CredentialAccount
                let storedInKeychain: Bool
            }
            CLIOutput.emitSuccess(
                command: "auth",
                payload: AuthSetPayload(account: account, storedInKeychain: true),
                asJSON: parsed.asJSON
            ) {
                "Stored API key for '\(account.rawValue)' securely in macOS Keychain."
            }

        case "verify":
            let accounts: [CredentialAccount]
            if let accRaw = parsed.positionals.first {
                guard let single = CredentialAccount(rawValue: accRaw) else {
                    throw CLIFailure(
                        code: "INVALID_ACCOUNT",
                        message: "Specify a valid account: gemini | storyteller | openai | custom_image.",
                        hint: "Example: dsw auth verify gemini --json"
                    )
                }
                accounts = [single]
            } else {
                accounts = CredentialAccount.allCases.filter { resolver.status(for: $0).configured }
            }

            var results: [CredentialVerificationResult] = []
            for account in accounts {
                if let secret = try? resolver.resolve(for: account) {
                    let res = await CredentialValidator.verify(account: account, apiKey: secret)
                    results.append(res)
                } else {
                    results.append(CredentialVerificationResult(
                        account: account,
                        state: .unconfigured,
                        message: "Not configured."
                    ))
                }
            }

            struct AuthVerifyPayload: Codable, Sendable {
                let allValid: Bool
                let results: [CredentialVerificationResult]
            }
            let allValid = !results.isEmpty && results.allSatisfy { $0.state == .valid }
            CLIOutput.emitSuccess(
                command: "auth",
                payload: AuthVerifyPayload(allValid: allValid, results: results),
                asJSON: parsed.asJSON
            ) {
                if results.isEmpty {
                    return "No configured API keys to verify."
                }
                return results.map { r in
                    "\(r.account.rawValue): [\(r.state.rawValue)] \(r.message)"
                }.joined(separator: "\n")
            }
            if !allValid {
                exit(1)
            }

        case "delete":
            guard let accRaw = parsed.positionals.first, let account = CredentialAccount(rawValue: accRaw) else {
                throw CLIFailure(
                    code: "INVALID_ACCOUNT",
                    message: "Specify a valid account: gemini | storyteller | openai | custom_image.",
                    hint: "Example: dsw auth delete gemini"
                )
            }
            try store.deleteSecret(for: account)
            struct AuthDeletePayload: Codable, Sendable {
                let account: CredentialAccount
                let deleted: Bool
            }
            CLIOutput.emitSuccess(
                command: "auth",
                payload: AuthDeletePayload(account: account, deleted: true),
                asJSON: parsed.asJSON
            ) {
                "Deleted Keychain API key for '\(account.rawValue)'."
            }

        default:
            throw CLIFailure(
                code: "UNKNOWN_AUTH_ACTION",
                message: "Unknown auth action '\(action)'.",
                hint: "Use `dsw auth status`, `dsw auth set <account>`, or `dsw auth delete <account>`."
            )
        }
    }

    private static func runStoryboard(_ raw: [String]) async throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: ["--idea", "--mode", "--frames", "--model", "--base-url"])
        guard let dirPath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory path is required.",
                hint: "Usage: dsw storyboard <project-dir> --idea \"<idea>\" [--mode comic] [--frames 12] [--draft-only] [--json]"
            )
        }
        guard let idea = parsed.option("--idea"), !idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIFailure(
                code: "MISSING_IDEA",
                message: "--idea is required for storyboard generation.",
                hint: "Pass --idea \"A tabby cat's 24 hours by a rainy bookstore window\"."
            )
        }

        let ws = try ProjectWorkspace.open(at: URL(fileURLWithPath: dirPath))
        let existing = try ws.loadRecipe()
        guard let mode = WallpaperMode(rawValue: parsed.option("--mode") ?? existing.mode.rawValue) else {
            throw CLIFailure(code: "INVALID_MODE", message: "Use --mode comic or --mode lighting.")
        }
        let frames = parsed.option("--frames").flatMap(Int.init)
        if parsed.option("--frames") != nil, frames == nil {
            throw CLIFailure(code: "INVALID_FRAME_COUNT", message: "Provide an integer for --frames.")
        }
        let baseURL = parsed.option("--base-url")
            ?? existing.providers?.storyteller?.baseURL
            ?? "https://generativelanguage.googleapis.com/v1beta/openai"
        let model = parsed.option("--model")
            ?? existing.providers?.storyteller?.model
            ?? "gemini-4-hydrogen"

        let apiKey = try CredentialResolver().resolve(for: .storyteller)
        let storyteller = OpenAICompatibleStoryteller(apiKey: apiKey, baseURL: baseURL, model: model)
        var draft = try await storyteller.generateRecipeDraft(StoryboardRequest(
            idea: idea,
            mode: mode,
            frameCount: frames,
            nightStart: existing.schedule.nightRange.start,
            nightEnd: existing.schedule.nightRange.end
        ))
        draft.providers = existing.providers
        draft.references = existing.references
        draft.schedule.driver = existing.schedule.driver
        draft.canvas.imageSize = existing.canvas.imageSize
        let validation = RecipeValidator.validate(draft, workspace: ws)
        guard validation.isValid else { throw HEICError.invalidRecipe(validation.issues) }
        if parsed.hasFlag("--draft-only") {
            struct Preview: Encodable, Sendable {
                let draft: Recipe
                let validation: ValidationReport
            }
            CLIOutput.emitSuccess(command: "storyboard", payload: Preview(draft: draft, validation: validation), asJSON: parsed.asJSON) {
                let scenes = draft.keyframes.map { "\($0.time.formatted)  \($0.light)  \($0.action)" }
                return (["Draft only · \(draft.title)", draft.styleBible.artStyle] + scenes).joined(separator: "\n")
            }
            return
        }
        guard try ws.loadRecipe() == existing else {
            throw CLIFailure(code: "STORYBOARD_CHANGED", message: "Project changed while drafting. Review changes and retry.")
        }
        try ws.saveRecipe(draft)

        struct StoryboardPayload: Codable, Sendable {
            let recipePath: String
            let title: String
            let mode: WallpaperMode
            let keyframeCount: Int
            let validation: ValidationReport
        }
        CLIOutput.emitSuccess(
            command: "storyboard",
            payload: StoryboardPayload(
                recipePath: ws.recipeURL.path,
                title: draft.title,
                mode: draft.mode,
                keyframeCount: draft.keyframes.count,
                validation: validation
            ),
            asJSON: parsed.asJSON
        ) {
            "Generated \(draft.keyframes.count)-frame \(draft.mode.rawValue) storyboard '\(draft.title)' -> \(ws.recipeURL.path)"
        }
    }

    private static func runGenerate(_ raw: [String]) async throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: ["--frame", "--model", "--api-style", "--size", "--base-url"])
        if parsed.hasFlag("--help", "-h") {
            printUsage()
            return
        }
        guard let dirPath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory path is required.",
                hint: "Usage: dsw generate <project-dir> [--anchor-only | --frame <id> | --regenerate-all] [--json]"
            )
        }

        let targetFrameID = parsed.option("--frame")
        let anchorOnly = parsed.hasFlag("--anchor-only")
        let regenerateAll = parsed.hasFlag("--regenerate-all")
        let explicitSkip = parsed.hasFlag("--skip-existing")
        let selectionCount = [targetFrameID != nil, anchorOnly, regenerateAll].filter { $0 }.count
        guard selectionCount <= 1, !(explicitSkip && (targetFrameID != nil || regenerateAll)) else {
            throw CLIFailure(
                code: "CONFLICTING_OPTIONS",
                message: "The requested generation options cannot be combined.",
                hint: "Use one of --anchor-only, --frame <id>, or --regenerate-all. Generation fills missing frames by default."
            )
        }

        let ws = try ProjectWorkspace.open(at: URL(fileURLWithPath: dirPath))
        let recipe = try ws.loadRecipe()
        let apiKey = try CredentialResolver().resolve(for: .gemini)

        let model = parsed.option("--model") ?? recipe.providers?.imageProvider.model ?? GeminiImageProvider.defaultModel
        let apiStyle: GeminiAPIStyle
        if let styleRaw = parsed.option("--api-style") {
            guard let parsedStyle = GeminiAPIStyle(rawValue: styleRaw) else {
                throw CLIFailure(
                    code: "INVALID_API_STYLE",
                    message: "Unsupported api-style '\(styleRaw)'.",
                    hint: "Use --api-style interactions or --api-style generateContent."
                )
            }
            apiStyle = parsedStyle
        } else {
            apiStyle = recipe.providers?.imageProvider.apiStyle ?? .interactions
        }

        let baseURL = parsed.option("--base-url") ?? recipe.providers?.imageProvider.baseURL ?? GeminiImageProvider.defaultBaseURL
        let sizeOverride: ImageSizePreset?
        if let sizeRaw = parsed.option("--size") {
            guard let preset = ImageSizePreset(rawValue: sizeRaw.uppercased()) else {
                throw CLIFailure(
                    code: "INVALID_IMAGE_SIZE",
                    message: "Unsupported image size '\(sizeRaw)'.",
                    hint: "Use --size 1K, 2K, or 4K."
                )
            }
            sizeOverride = preset
        } else {
            sizeOverride = nil
        }

        let provider = GeminiImageProvider(
            apiKey: apiKey,
            model: model,
            apiStyle: apiStyle,
            baseURL: baseURL
        )

        let asJSON = parsed.asJSON
        let records = try await GenerationOrchestrator.generate(
            workspace: ws,
            provider: provider,
            targetFrameID: targetFrameID,
            anchorOnly: anchorOnly,
            skipExisting: !regenerateAll,
            imageSizeOverride: sizeOverride
        ) { current, total, frameID in
            if !asJSON {
                fputs("[\(current)/\(total)] Generating frame '\(frameID)'...\n", stderr)
            }
        }

        struct GeneratePayload: Codable, Sendable {
            let model: String
            let apiStyle: GeminiAPIStyle
            let generatedCount: Int
            let frames: [GeneratedFrameRecord]
        }
        CLIOutput.emitSuccess(
            command: "generate",
            payload: GeneratePayload(
                model: model,
                apiStyle: apiStyle,
                generatedCount: records.count,
                frames: records
            ),
            asJSON: asJSON
        ) {
            if records.isEmpty { return "No missing frames to generate." }
            return records.map { "Generated \($0.frameID) (\($0.mode)) -> \($0.outputPath)" }.joined(separator: "\n")
        }
    }

    private static func runQA(_ raw: [String]) throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: [])
        guard let dirPath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory path is required.",
                hint: "Usage: dsw qa <project-dir> [--auto-align] [--json]"
            )
        }
        let ws = try ProjectWorkspace.open(at: URL(fileURLWithPath: dirPath))
        let report = try AlignmentQAEngine.evaluate(workspace: ws, autoAlign: parsed.hasFlag("--auto-align"))

        // Persist latest QA report inside previews/qa-report.json for app & agent reuse.
        try ws.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let reportData = try? encoder.encode(report) {
            try? reportData.write(to: ws.previewsDirectory.appendingPathComponent("qa-report.json"), options: .atomic)
        }

        CLIOutput.emitSuccess(command: "qa", payload: report, asJSON: parsed.asJSON) {
            var lines: [String] = [
                "QA \(report.passed ? "PASSED" : "ATTENTION REQUIRED") (\(report.mode.rawValue), anchor=\(report.anchorFrameID ?? "none"))",
            ]
            for f in report.frames {
                lines.append("  [\(f.status.rawValue)] \(f.frameID): \(f.message)")
            }
            return lines.joined(separator: "\n")
        }

        if !report.passed {
            exit(2)
        }
    }

    private static func runPreview(_ raw: [String]) throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: ["--frame", "-o", "--output"])
        guard let dirPath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory path is required.",
                hint: "Usage: dsw preview <project-dir> [--contact-sheet] [--safe-area] [--frame <id>] [--json]"
            )
        }
        let ws = try ProjectWorkspace.open(at: URL(fileURLWithPath: dirPath))
        let recipe = try ws.loadRecipe()
        try ws.ensureDirectoriesExist()

        let includeSafeArea = parsed.hasFlag("--safe-area")
        let outputPathOverride = parsed.option("-o", "--output")

        struct PreviewPayload: Codable, Sendable {
            let kind: String
            let outputPath: String
            let width: Int
            let height: Int
            let includeSafeArea: Bool
        }

        if let frameID = parsed.option("--frame") {
            guard let frameURL = ws.resolveFrameURL(for: frameID) else {
                throw WorkspaceError.frameNotFound(frameID)
            }
            let cgImg = try ImageCodec.loadCGImage(at: frameURL)
            let kf = recipe.keyframes.first { $0.id == frameID }
            let label = kf.map { "\($0.time.formatted)  \($0.id)" } ?? frameID
            let rendered = try PreviewRenderer.renderSafeAreaOverlay(image: cgImg, label: label)
            let outURL = outputPathOverride.map { URL(fileURLWithPath: $0) }
                ?? ws.previewsDirectory.appendingPathComponent("safe-area-\(frameID).png")
            try ImageCodec.writePNG(rendered, to: outURL)

            CLIOutput.emitSuccess(
                command: "preview",
                payload: PreviewPayload(
                    kind: "single_frame_safe_area",
                    outputPath: outURL.path,
                    width: rendered.width,
                    height: rendered.height,
                    includeSafeArea: true
                ),
                asJSON: parsed.asJSON
            ) {
                "Rendered safe-area preview -> \(outURL.path) (\(rendered.width)x\(rendered.height))"
            }
            return
        }

        // Default: contact sheet across all keyframes (with optional QA badges if qa-report.json exists)
        var qaMap: [String: QAStatus] = [:]
        let qaFile = ws.previewsDirectory.appendingPathComponent("qa-report.json")
        if let qaData = try? Data(contentsOf: qaFile),
           let qaReport = try? JSONDecoder().decode(QAReport.self, from: qaData) {
            for f in qaReport.frames {
                qaMap[f.frameID] = f.status
            }
        }

        let entries: [ContactSheetEntry] = recipe.keyframes.map { kf in
            let img = ws.resolveFrameURL(for: kf.id).flatMap { try? ImageCodec.loadCGImage(at: $0) }
            return ContactSheetEntry(
                frameID: kf.id,
                timeLabel: kf.time.formatted,
                status: qaMap[kf.id],
                image: img
            )
        }

        let sheet = try PreviewRenderer.renderContactSheet(
            entries: entries,
            title: recipe.title,
            includeSafeArea: includeSafeArea || !parsed.hasFlag("--no-safe-area")
        )
        let outURL = outputPathOverride.map { URL(fileURLWithPath: $0) }
            ?? ws.previewsDirectory.appendingPathComponent("contact-sheet.png")
        try ImageCodec.writePNG(sheet, to: outURL)

        CLIOutput.emitSuccess(
            command: "preview",
            payload: PreviewPayload(
                kind: "contact_sheet",
                outputPath: outURL.path,
                width: sheet.width,
                height: sheet.height,
                includeSafeArea: includeSafeArea || !parsed.hasFlag("--no-safe-area")
            ),
            asJSON: parsed.asJSON
        ) {
            "Rendered contact sheet (\(entries.count) frames) -> \(outURL.path) (\(sheet.width)x\(sheet.height))"
        }
    }

    private static func runPack(_ raw: [String]) throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: ["-o", "--output", "--quality"])
        guard let dirPath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory path is required.",
                hint: "Usage: dsw pack <project-dir> [-o <output.heic>] [--auto-align] [--json]"
            )
        }
        let ws = try ProjectWorkspace.open(at: URL(fileURLWithPath: dirPath))
        let outURL = parsed.option("-o", "--output").map { URL(fileURLWithPath: $0) }
        let quality = parsed.option("--quality").flatMap(Double.init) ?? 0.88
        let asJSON = parsed.asJSON

        let result = try HEICPacker.pack(
            workspace: ws,
            outputURL: outURL,
            compressionQuality: quality,
            autoAlign: parsed.hasFlag("--auto-align"),
            skipQA: parsed.hasFlag("--skip-qa")
        ) { current, total, label in
            if !asJSON {
                fputs("  [\(current)/\(total)] \(label)\n", stderr)
            }
        }

        CLIOutput.emitSuccess(command: "pack", payload: result, asJSON: asJSON) {
            let mb = Double(result.fileSizeBytes) / (1024.0 * 1024.0)
            return String(
                format: "Packed %d frames (%dx%d, %@) -> %@ (%.2f MB)\nOpen in Finder and apply in macOS System Settings -> Wallpaper.",
                result.frameCount,
                result.width,
                result.height,
                result.mode.rawValue,
                result.outputPath,
                mb
            )
        }
    }

    private static func runInspect(_ raw: [String]) throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: [])
        guard let filePath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Path to a .heic file is required.",
                hint: "Usage: dsw inspect <wallpaper.heic> [--json]"
            )
        }
        let report = try HEICInspector.inspect(url: URL(fileURLWithPath: filePath))
        CLIOutput.emitSuccess(command: "inspect", payload: report, asJSON: parsed.asJSON) {
            let mb = Double(report.fileSizeBytes) / (1024.0 * 1024.0)
            let metaDesc: String
            if let solar = report.solar {
                metaDesc = "apple_desktop:solar detected (light=\(solar.lightFrameIndex), dark=\(solar.darkFrameIndex), solarEntries=\(solar.solarEntries.count))"
            } else if let h24 = report.h24 {
                metaDesc = "apple_desktop:h24 detected (light=\(h24.lightFrameIndex), dark=\(h24.darkFrameIndex), entries=\(h24.timeEntries.count))"
            } else {
                metaDesc = "apple_desktop metadata NOT FOUND"
            }
            return String(format: "%@: %dx%d, %d frames, %.2f MB\n%@", report.filePath, report.width, report.height, report.frameCount, mb, metaDesc)
        }
    }

    private static func runExportRecipe(_ raw: [String]) throws {
        let parsed = try ParsedArgs.parse(raw, valueOptions: ["-o", "--output"])
        guard let dirPath = parsed.positionals.first else {
            throw CLIFailure(
                code: "MISSING_ARGUMENT",
                message: "Project directory path is required.",
                hint: "Usage: dsw export-recipe <project-dir> -o <shareable-recipe.json> [--json]"
            )
        }
        guard let outPath = parsed.option("-o", "--output") else {
            throw CLIFailure(
                code: "MISSING_OUTPUT",
                message: "Output path (-o) is required.",
                hint: "Example: dsw export-recipe ./my-cat -o ./my-cat-recipe.json"
            )
        }
        let ws = try ProjectWorkspace.open(at: URL(fileURLWithPath: dirPath))
        let sanitized = try ws.loadRecipe().exportSanitized()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(sanitized)
        data.append(0x0A)
        let outURL = URL(fileURLWithPath: outPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: outURL, options: .atomic)

        struct ExportPayload: Codable, Sendable {
            let outputPath: String
            let title: String
            let mode: WallpaperMode
        }
        CLIOutput.emitSuccess(
            command: "export-recipe",
            payload: ExportPayload(outputPath: outURL.path, title: sanitized.title, mode: sanitized.mode),
            asJSON: parsed.asJSON
        ) {
            "Exported clean shareable recipe (no images, no API keys) -> \(outURL.path)"
        }
    }

    // MARK: - Usage

    private static func printUsage() {
        print("""
        dsw \(DynamicStoryCore.version) — Dynamic Story Wallpaper CLI (macOS native HEIC)

        Usage:
          dsw init <dir> --mode <lighting|comic> [--title <name>] [--overwrite] [--json]
          dsw validate <project-dir|project.json> [--json]
          dsw auth <status|set|delete> [gemini|storyteller|openai] [--from-stdin] [--json]
          dsw storyboard <project-dir> --idea "<prompt>" [--mode <lighting|comic>] [--frames <N>] [--draft-only] [--json]
          dsw generate <project-dir> [--anchor-only | --frame <id> | --regenerate-all] [--model <id>] [--api-style <interactions|generateContent>] [--size <1K|2K|4K>] [--json]
          dsw qa <project-dir> [--auto-align] [--json]
          dsw preview <project-dir> [--contact-sheet] [--safe-area] [--frame <id>] [-o <path.png>] [--json]
          dsw pack <project-dir> [-o <path.heic>] [--quality <0.1..1.0>] [--auto-align] [--skip-qa (comic only)] [--json]
          dsw inspect <file.heic> [--json]
          dsw export-recipe <project-dir> -o <recipe.json> [--json]
          dsw --version [--json]

        Every command supports `--json` for structured machine-readable output.
        Generate fills missing frames by default. `--skip-existing` is accepted for compatibility.
        """)
    }
}
