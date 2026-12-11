# AGENTS.md — Dynamic Story Wallpaper

This repository (`dynamic-story-wallpaper`) is a **BYOK, zero-battery-drain macOS native dynamic wallpaper studio** designed for both humans (`Dynamic Story Wallpaper.app`) and AI agents (`dsw` CLI + Skill).

## Authoritative Specification

- Product Single Source of Truth (SSOT): [docs/PRODUCT_SSOT.md](docs/PRODUCT_SSOT.md)
- Recipe JSON Schema (v1): [docs/schemas/project.schema.json](docs/schemas/project.schema.json)
- Agent Workflow Skill: [skills/dynamic-story-wallpaper/SKILL.md](skills/dynamic-story-wallpaper/SKILL.md)

## If You Are an Agent Creating a Wallpaper for a User

Read and follow [skills/dynamic-story-wallpaper/SKILL.md](skills/dynamic-story-wallpaper/SKILL.md) before generating images.

Quick command map (all commands support `--json` and non-interactive exit codes):
```bash
swift build
swift run dsw init <project-dir> --mode <lighting|comic> --title "<Title>" --json
swift run dsw validate <project-dir> --json
swift run dsw auth status --json
swift run dsw generate <project-dir> --anchor-only --json
swift run dsw preview <project-dir> --frame <first-id> --safe-area --json
swift run dsw generate <project-dir> --json
swift run dsw qa <project-dir> --auto-align --json
swift run dsw preview <project-dir> --contact-sheet --safe-area --json
swift run dsw pack <project-dir> --json
swift run dsw inspect <project-dir>/output/<name>.heic --json
```

Key non-negotiable rules:
1. Always confirm the storyboard (`project.json`) before generating images, and confirm the anchor frame before batch generation.
2. Never blend pixels in `comic` mode; always pass alignment QA in `lighting` mode.
3. Never write API keys into `project.json`, logs, or commits. Keys live in macOS Login Keychain (`dsw auth set <account>`) or process environment variables.
4. Export `.heic` only; guide the user to apply it via macOS System Settings -> Wallpaper.

## If You Are Developing or Extending This Repository

### Repository Layout
- `Package.swift` — Swift 6.0 / macOS 14+ package with **zero external Swift dependencies**.
- `Sources/DynamicStoryCore/` — Shared core library (`Recipe`, `Workspace`, `Imaging`, `QA`, `HEIC`, `Security`, `Providers`).
- `Sources/DynamicStoryCLI/` — Machine-first `dsw` CLI executable.
- `Tests/DynamicStoryCoreTests/` — Swift Testing suite (offline, uses in-memory stores & mock HTTP transports).
- `App/` — Native macOS SwiftUI app generated via `xcodegen` (`App/project.yml`) linking local `DynamicStoryCore`.
- `skills/dynamic-story-wallpaper/` — Reusable cross-agent skill definition.

### Build & Verification Commands
```bash
swift build
swift test
./scripts/generate-app-project.sh
xcodebuild -project App/DynamicStoryWallpaper.xcodeproj -scheme DynamicStoryWallpaper -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

### Engineering Conventions
- Keep `DynamicStoryCore` 100% Apple-native (no third-party SwiftPM dependencies).
- Every public type crossing async boundaries must conform to `Sendable` under Swift 6 strict concurrency.
- App and CLI share transparent project folders (`project.json`, `references/`, `frames/`, `history/`, `previews/`, `output/`) and classic macOS Login Keychain (`io.github.dynamic-story-wallpaper.credentials`).
- Keep `docs/PRODUCT_SSOT.md`, `docs/schemas/project.schema.json`, and `skills/dynamic-story-wallpaper/SKILL.md` synchronized with any code contract changes.
