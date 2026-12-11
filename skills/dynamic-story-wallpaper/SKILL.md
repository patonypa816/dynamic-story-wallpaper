---
name: dynamic-story-wallpaper
description: Create zero-battery-drain native macOS 24-hour dynamic wallpapers (.heic with apple_desktop:h24 metadata) end-to-end using the `dsw` CLI — supporting both Lighting Mode (Linear RGB interpolation + alignment QA) and Comic Mode (story panels with zero ghosting), with either built-in Gemini generation or BYO-Images.
---

# Dynamic Story Wallpaper — Agent Workflow Skill

Use this skill whenever the user asks you to design, generate, review, repair, or pack a macOS 24-hour native dynamic wallpaper (`.heic`) with `dynamic-story-wallpaper`.

## 1. Mode Decision Tree

Choose the pipeline before creating `project.json`:

- **`lighting` (光影线)**: Fixed-camera landscapes, desk/window scenes, or user photos where geometry stays locked and only lighting/sky/atmosphere changes across 24 hours.
  - Use **4–8 keyframes**; `dsw pack` expands them via **Linear RGB** interpolation (default 24 frames, night plateau reused).
  - Strict pixel-alignment QA applies: `<= 1px` passes, `1–6px` rigid shift can be auto-aligned (`--auto-align`), `> 6px` or structural drift is rejected and must be regenerated.
- **`comic` (漫画线)**: Moving characters, evolving props, or 24-hour story strips.
  - Use **8–24 independent keyframes** (`schedule.targetFrameCount` MUST equal `keyframes.count`).
  - **NEVER pixel-blend** comic frames (`dsw pack` switches panels directly on schedule to prevent ghosting).

## 2. Mandatory Safety & Human-in-the-Loop Gates

Always enforce these four rules:

1. **Gate 1 — Storyboard Approval Before Spending Image Credits**:
   Initialize the workspace and write/refine `project.json` (conforming to `docs/schemas/project.schema.json`), run `dsw validate <dir> --json`, and present the title, mode, schedule, and keyframe list to the user for confirmation **before generating any images**.
2. **Gate 2 — Anchor Trial Before Batch Generation**:
   Generate (or import) **only the first anchor frame** (`dsw generate <dir> --anchor-only --json`), render its safe-area overlay (`dsw preview <dir> --frame <first-id> --safe-area --json`), inspect it visually if you have vision, and ask the user to confirm the art style, composition, and macOS safe-area clearances **before generating the remaining keyframes**.
3. **Zero Secret Exposure**:
   NEVER ask the user to paste raw API keys into `project.json` or commit them. Check status with `dsw auth status --json`. If `gemini` is not configured, instruct the user to run `dsw auth set gemini` in their own terminal (or enter it in the macOS app settings) so keys stay inside macOS Login Keychain.
4. **Export-Only Delivery Boundary**:
   After packing and inspecting the `.heic`, report the output path (optionally reveal it in Finder via `open -R <file.heic>` if requested) and instruct the user to apply it manually in **macOS System Settings -> Wallpaper**. Do NOT silently mutate macOS desktop wallpaper settings.

## 3. Standard End-to-End Pipeline

Use `dsw` directly if installed on `PATH`, or invoke `swift run dsw` from the repository root. Always pass `--json` when scripting so outputs are structured and machine-readable.

### Step A — Initialize & Validate
```bash
dsw init <project-dir> --mode <lighting|comic> [--driver <time|solar>] --title "<Title>" --json
# Edit <project-dir>/project.json (or call `dsw storyboard` if storyteller LLM is configured)
dsw validate <project-dir> --json
```
- Use `--driver time` (default) for fixed 24-hour clock schedules (`apple_desktop:h24`).
- Use `--driver solar` for local sunrise/sunset tracking (`apple_desktop:solar`, ideal for lighting wallpapers).

Keep key subjects inside the macOS safe area in every prompt:
- Avoid top **10%** (menu bar & MacBook notch), bottom **12%** (Dock), right **8%** (desktop icons), and outer **5% left/right** (`16:10` MacBook display crop zone on a `16:9` canvas).

### Step B — Choose Image Source Channel

- **Channel 1 — Built-in Gemini Image API (`dsw generate`)**:
  ```bash
  dsw auth status --json
  # Gate 2: Anchor only first
  dsw generate <project-dir> --anchor-only --json
  dsw preview <project-dir> --frame <first-id> --safe-area --json
  # After user approves the anchor, generate all remaining frames:
  dsw generate <project-dir> --json
  ```
- **Channel 2 — BYO-Images (External Agent / Custom Tool / User Photos)**:
  Place images directly into `<project-dir>/frames/<keyframe-id>.png` (also accepts `.jpg`, `.jpeg`, `.webp`) with matching 16:9 resolution, then skip straight to Step C.
  If starting from a user's own photo/artwork, copy it into `<project-dir>/references/anchor.png` and set `references.anchorImage = "references/anchor.png"` in `project.json`.

### Step C — Automated QA, Visual Contact Sheet & Single-Frame Rework Loop
```bash
dsw qa <project-dir> --json
```
- If `qa` reports `needs_auto_align` (1–6px rigid shift in `lighting` mode), re-run `dsw qa <project-dir> --auto-align --json` (originals are safely archived to `history/`).
- If `qa` reports `rejected` (drift > 6px or structural mismatch), regenerate **only** the offending frame(s):
  ```bash
  dsw generate <project-dir> --frame <bad-id> --json
  ```
- Render a global contact sheet with timestamps, QA status badges, and macOS safe-area guides:
  ```bash
  dsw preview <project-dir> --contact-sheet --safe-area --json
  ```
  Read `<project-dir>/previews/contact-sheet.png` with your vision tool to verify character/style consistency and ensure no key subject is obscured by the menu bar or Dock.

### Step D — Pack Native `.heic` & Verify `apple_desktop:h24` Metadata
```bash
dsw pack <project-dir> --json
dsw inspect <project-dir>/output/<name>.heic --json
```
Confirm `h24` metadata is present with valid `lightFrameIndex`, `darkFrameIndex`, and sorted `timeEntries`.

### Step E — Optional Clean Recipe Export for Community Sharing
```bash
dsw export-recipe <project-dir> -o <shareable-recipe.json> --json
```
This strips local reference file paths and contains zero images and zero API keys.
