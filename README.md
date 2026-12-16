# Dynamic Story Wallpaper

[简体中文](README.zh-CN.md) · macOS 14+ · Apple silicon and Intel · [MIT](LICENSE)

Turn a set of pictures into a native Mac wallpaper that changes throughout the day. Arrange eight illustrated scenes on a clock, or blend four fixed-camera views into a sunrise-to-night sequence. Once you set the exported `.heic` as your wallpaper, you can quit the app.

![The Mac app playing a day on the windowsill, from the cat waking up to falling asleep](docs/media/preview.gif)

*The timeline runs at preview speed. macOS controls the actual desktop transitions.*

## Try the v0.9 beta candidate

This repository is private during testing. There is no public download yet. A DMG marked `local-test` is an ad hoc build for the Mac that built it. See the [build and distribution notes](docs/DISTRIBUTION.md) for the separate signing and notarization steps.

| Use the Mac app | Ask your coding agent |
| --- | --- |
| [Build from source](#build-from-source) or open your local test build. Click **A Day on the Windowsill**, press **⌥⌘P** to play, then **⌘E** to export. No key is required. | Give your agent this checkout and the [workflow](skills/dynamic-story-wallpaper/SKILL.md). Try “Make a working copy of the Five Elements example. Run the offline checks, export the solar HEIC and inspect it. Leave my desktop unchanged.” |

**Two examples are included.** Opening a card in the app creates an editable copy under `~/Library/Application Support/Dynamic Story Wallpaper/Examples/`. Press **⇧⌘R** to find it. The originals stay in the app.

| Project | Artwork | Playback |
| --- | --- | --- |
| [A Day on the Windowsill](templates/window-cat) | Eight illustrated scenes, 2560 × 1440 | Each panel appears at its own clock time. No blending. |
| [Five Elements](templates/five-elements) | Four aligned paintings, 2560 × 1440 | Linear-light interpolation creates 24 frames for a solar schedule. |

## Make a wallpaper with your pictures

1. Choose **Start with Your Images**. Pick **Story** for moving people, animals or objects. Pick **Lighting** for a locked camera and a changing sky. Choose a new folder.
2. Drag a photo onto each scene and set its time. The first saved frame sets the canvas. If a new image differs, check the center crop before importing it. To fix a folder with mixed sizes, use **Export → Fit**. Originals that were already in the project go into `history/`.
3. Scrub the timeline, toggle the safe area with **⇧⌘G** and compare frames in **Review**. Lighting checks can reject changing waves, clouds or strong shadows even when buildings line up. Check the affected image against the anchor. Only small rigid shifts can be auto-aligned.
4. Choose **Export**. After verification, reveal the file in Finder and keep it in a permanent location. Go to **System Settings → Wallpaper**, add the file and choose **Dynamic** where available. The app never sets your wallpaper for you.

A successful file check verifies the embedded schedule and cover indices. Test the desktop separately. In solar mode the preview times are editing guides.

## Run the example locally

From a checkout with Swift 6, run this block in Terminal. It copies the English example into a fresh directory, uses no network services and leaves the result on disk.

```bash
(
  set -e
  swift build
  dsw="$PWD/.build/debug/dsw"
  project="$(mktemp -d "$HOME/DSW-Example.XXXXXXXX")"
  cp templates/window-cat/project.en.json "$project/project.json"
  cp -R templates/window-cat/frames "$project/frames"
  "$dsw" validate "$project" --json
  "$dsw" qa "$project" --json
  "$dsw" preview "$project" --contact-sheet --safe-area --json
  "$dsw" pack "$project" -o "$project/output/window-cat.heic" --json
  "$dsw" inspect "$project/output/window-cat.heic" --json
)
```

For the remaining commands, use `./.build/debug/dsw` in place of `dsw` from the repository root unless you have installed the CLI on your `PATH`.

`validate` checks the recipe, reports existing frame counts and flags problems such as mixed sizes. It can succeed with missing frames. `qa` exits with code 2 when a report was created but images failed. Check both the exit code and `data.passed` before packing. A clock schedule may have an extra entry at midnight to keep the last panel visible.

## Optional AI tools

The app can turn an idea into a storyboard, then edit one picture at a time. Choose the writing and image services independently in **Settings**. A compatible text service can draft scenes. The app supports Gemini and OpenAI-compatible image editing. The CLI's built-in image path uses Gemini. You can also supply all images yourself.

- Review the text, approve one trial image and check it before filling missing scenes. **Redraw** sends the current image as the primary input, with any listed references. A one-time revision leaves the storyboard intact.
- Review the recipient, model, size and image list. Providers may charge for inputs and outputs. Cancellation cannot recall a request already sent.
- To preview a one-frame edit offline, try `dsw generate <project> --frame k04 --dry-run --json` on the working copy. To proceed after approval, replace `--dry-run` with `--expect-plan <planID>` and keep the other options. This rejects changes to the plan. Omitting both flags can send a paid request immediately. Refer to the [agent workflow](skills/dynamic-story-wallpaper/SKILL.md) for approval steps and failure handling.

## Privacy and upgrades

Opening, editing, checking and exporting local projects work offline. Saving a key in the app also verifies it online. CLI users can use `dsw auth set gemini` in a private terminal and run `dsw auth status --json` locally. Never put credentials in a recipe, issue, chat or log.

v0.9 ignores legacy recipe service addresses. Re-enter older standalone storyteller and gateway keys for the intended address. Official Google and OpenAI writing services can reuse their respective image keys. [Privacy and key migration](docs/PRIVACY.md) explains what leaves your Mac and when.

To share just the creative recipe use `dsw export-recipe <project> -o story.json --json`. This drops image paths and service settings. Check free text for personal content before sharing. A project folder includes original pictures and revision history.

## Build from source

The Swift package uses Apple frameworks and has no third-party package dependencies. The GUI build requires Xcode with the macOS 26 SDK or newer, and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The deployment target remains macOS 14.

```bash
swift build
swift test
./scripts/check-samples.sh
./scripts/generate-app-project.sh
open App/DynamicStoryWallpaper.xcodeproj
```

Select **My Mac** and run **DynamicStoryWallpaper**. The sample checks use `jq`. To make a local universal disk image from a Git checkout, run `./scripts/package-dmg.sh --output-dir "$PWD/output/beta-local" --with-cli`. Use an unused output folder. The bundled command is `CLI/dsw`.

## Feedback and license

Include your macOS version, chip, app or CLI version, sample name and the smallest steps that reproduce the problem. For desktop timing issues, include the schedule type and whether the file was set to Dynamic. Keep private projects, signed URLs and API keys out of reports.

[Contributing](CONTRIBUTING.md) · [Product specification](docs/PRODUCT_SSOT.md) · [Recipe schema](docs/schemas/project.schema.json) · [MIT license](LICENSE) · [Sample credits](templates/NOTICE.md)
