---
name: dynamic-story-wallpaper
description: Create, review or pack native macOS dynamic HEIC wallpapers with dsw. Use for clock (h24) and solar schedules, lighting alignment, comic panels and supplied frames or Gemini generation.
---

# Dynamic Story Wallpaper

Choose the shortest path that meets the request.

- Inspecting an existing HEIC only? Run only `dsw inspect <existing.heic> --json`. Use the inspection criteria in Step D. Skip initialization, generation and packing.
- Packing supplied frames? Check the existing recipe and frame IDs, then run QA and packing. Skip generation and account setup. Keep originals intact.
- Generating or replacing artwork? Follow the storyboard and anchor approvals below. Reuse approvals only for the same plan and scope.

## 1. Mode Decision Tree

Choose the pipeline before creating `project.json`:

- **`lighting` (光影线)**: Fixed-camera landscapes, desk/window scenes, or user photos where geometry stays locked and only lighting/sky/atmosphere changes across 24 hours.
  - Use **4–8 keyframes**; `dsw pack` expands them via **Linear RGB** interpolation (default 24 frames, night plateau reused).
  - Strict pixel-alignment QA applies: `<= 1px` passes, `> 1px through 6px` rigid shift can be auto-aligned (`--auto-align`), `> 6px` or structural drift fails QA. Repair or replace the affected frame within scope.
- **`comic` (漫画线)**: Moving characters, evolving props, or 24-hour story strips.
  - Use **8–24 independent keyframes** (`schedule.targetFrameCount` MUST equal `keyframes.count`).
  - **NEVER pixel-blend** comic frames (`dsw pack` switches panels directly on schedule to prevent ghosting).

## 2. Generation approvals and delivery boundaries

For a loose idea, offer three distinct **text** directions and let the user choose or refine one. A specific brief can go directly to a draft. Use optional `styleBible.characterGuide` and `styleBible.sceneGuide` for persistent character details, camera and layout. Normal prompts reuse them at every drawing step. A per-frame `promptOverride` replaces the composed prompt, so include any required continuity and safe-area details there.

Before each approved drawing stage, state which frames, how many, the selected model, requested size and any reference images sent to the provider. Estimate charges from an explicitly supplied rate and currency for that request. Otherwise say the amount is unknown. Never assume a model or an image request is free.

1. **Gate 1 — Storyboard Approval Before Spending Image Credits**:
   For a new workspace initialize it first. Write or refine `project.json` (conforming to `docs/schemas/project.schema.json`), run `dsw validate <dir> --json`, and present the title, mode, schedule, and keyframe list to the user for confirmation **before generating any images**.
2. **Gate 2 — Anchor Trial Before Batch Generation**:
   Generate or import **one anchor frame**. Start with `dsw generate <dir> --anchor-only --json` for a new project or use `--frame <id>` for a chosen missing scene. Render its safe-area overlay (`dsw preview <dir> --frame <anchor-id> --safe-area --json`), inspect it visually if you have vision, and ask the user to confirm the art style, composition, and macOS safe-area clearances **before generating the remaining keyframes**.
3. **Zero Secret Exposure**:
   NEVER ask the user to paste raw API keys into `project.json` or commit them. For built-in Gemini generation, check status with `dsw auth status --json`. If `gemini` is not configured, instruct the user to run `dsw auth set gemini` in their own terminal (or enter it in the macOS app settings) so keys stay inside macOS Login Keychain.
4. **Export-Only Delivery Boundary**:
   After packing and inspecting the `.heic`, report the output path (optionally reveal it in Finder via `open -R <file.heic>` if requested) and instruct the user to apply it manually in **macOS System Settings -> Wallpaper**. Do NOT silently mutate macOS desktop wallpaper settings.

## 3. Standard End-to-End Pipeline

Reuse an existing project without reinitializing it. Use `dsw` directly if installed on `PATH`, or invoke `swift run dsw` from the repository root. Always pass `--json` when scripting so outputs are structured and machine-readable.

### Step A — Initialize & Validate

```bash
dsw init <project-dir> --mode <lighting|comic> [--driver <time|solar>] --title "<Title>" --json
# Edit <project-dir>/project.json, or preview with an authorized storyteller call before saving.
# dsw storyboard <project-dir> --idea "<idea>" --draft-only --json
dsw validate <project-dir> --json
```
Use `data.draft` from a preview to apply the reviewed content without a second text request. Omitting `--draft-only` generates and writes a new storyboard. Preserve existing artwork by saving a different story to a fresh project.

Verify a zero exit status, `ok: true` and `data.isValid: true`. A valid recipe can still have missing images. Check actual files in Step C before packing.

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
  dsw preview <project-dir> --frame <anchor-id> --safe-area --json
  # After user approves the anchor, generate all remaining frames:
  dsw generate <project-dir> --skip-existing --json
  ```
  Generation fills only missing frames by default. Reuse this command to resume. The first frame saved through the App or CLI is pinned in `references/anchor-frame.txt`. An available `references.anchorImage` takes priority for generation. For projects without a valid pin, check the first recipe frame, then the earliest available scene. An existing anchor frame makes `--anchor-only` a no-op. Use `--frame <id>` for intentional single-frame edits. Only run `--regenerate-all` when the user explicitly requests a full redraw.
- **Channel 2 — BYO-Images (External Agent / Custom Tool / User Photos)**:
  Place images directly into `<project-dir>/frames/<keyframe-id>.png` (also accepts `.jpg`, `.jpeg`, `.webp`) with matching 16:9 resolution, then skip straight to Step C.
  If starting from a user's own photo/artwork, copy it into `<project-dir>/references/anchor.png` and set `references.anchorImage = "references/anchor.png"` in `project.json`.

### Step C — Automated QA, Visual Contact Sheet & Single-Frame Rework Loop

The App runs a read-only image check after filling the set and allows comparing each moment with the previous one or the anchor. Check character, props and camera continuity visually. A technical QA pass alone cannot confirm those details. In the App, an optional redraw instruction applies to that request only.
```bash
dsw qa <project-dir> --json
```
Check the process exit status and `data.passed`. QA can return `ok: true` with exit code 2 when the report was produced but frames failed. Continue to packing only with exit code 0, `ok: true` and `data.passed: true`. Identify missing, rejected or misaligned frames in `data.frames`. A review-only request should use a scratch copy if the command writes reports.

- If `qa` reports `needs_auto_align` in `lighting` mode and frame repair is in scope, re-run `dsw qa <project-dir> --auto-align --json` (originals are safely archived to `history/`).
- If `qa` reports `rejected` (drift > 6px or structural mismatch), identify the offending frames. For review or pack-only work, report them and keep supplied images unchanged. For approved generation, rework only affected frames and repeat QA.
  ```bash
  dsw generate <project-dir> --frame <bad-id> --json
  ```
- Render a global contact sheet with timestamps, QA status badges, and macOS safe-area guides:
  ```bash
  dsw preview <project-dir> --contact-sheet --safe-area --json
  ```
  Read `<project-dir>/previews/contact-sheet.png` with your vision tool to verify character/style consistency and ensure no key subject is obscured by the menu bar or Dock.

### Step D — Pack after passing QA and inspect the actual output
For a packing request, run `dsw pack <project-dir> --json` and use the actual HEIC output path. Lighting exports always run alignment QA. Packing checks the file against the render plan before replacing the previous export. To inspect a new or existing file run `dsw inspect <file.heic> --json`.
Check the exit code and `ok` for each command and read the inspection report in `data`. Confirm positive dimensions and `frameCount`. Compare with the recipe when available. Use `schedule.driver` when available, otherwise identify the metadata actually present. Flag missing or mismatched metadata.

- `time` uses `h24`. Verify nonempty `timeEntries` sorted by `timeFraction`. Several schedule entries may reference the same frame, so their count can exceed `frameCount`.
- `solar` uses `solar`. Verify nonempty `solarEntries` and finite `altitude` and `azimuth` for each entry. Compare them to the plan when supplied. A solar file can legitimately omit `h24`.
- In the selected metadata, check `lightFrameIndex`, `darkFrameIndex` and each `frameIndex` are integers from 0 to `frameCount - 1`. Distinguish metadata validation from observing a transition on macOS.

### Step E — Optional Clean Recipe Export for Community Sharing
```bash
dsw export-recipe <project-dir> -o <shareable-recipe.json> --json
```
Inspect the export for private paths, images and credentials before sharing. Exporting locally does not authorize publication.
