#!/bin/bash
# Exercise the same offline commands a new user or an agent runs. Only temporary copies are writable.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
dsw="${1:-.build/debug/dsw}"
[[ -x "$dsw" ]] || { echo 'Run swift build first, or pass the path to dsw.' >&2; exit 1; }
command -v jq >/dev/null || { echo 'The sample checks require jq.' >&2; exit 1; }
work="$(mktemp -d "${TMPDIR:-/tmp}/dsw-samples.XXXXXXXX")"
trap 'find "$work" -depth -delete' EXIT
unset GEMINI_API_KEY GOOGLE_API_KEY OPENAI_API_KEY DSW_STORYTELLER_API_KEY DSW_CUSTOM_IMAGE_API_KEY

for name in window-cat five-elements; do
  source_dir="$root/templates/$name"
  project="$work/$name"
  mkdir "$project"
  cp -R "$source_dir/frames" "$project/frames"
  for recipe in project.en.json project.json; do
    cp "$source_dir/$recipe" "$project/project.json"
    jq -e 'has("providers") == false and has("references") == false' "$project/project.json" >/dev/null
    "$dsw" validate "$project" --json | jq -e '
      .ok and .data.isValid and .data.issues == [] and .data.keyframeCount == .data.existingFrameFiles' >/dev/null
  done
  "$dsw" qa "$project" --json | jq -e '.ok and .data.passed' >/dev/null
  "$dsw" preview "$project" --contact-sheet --safe-area --json | jq -e '.ok and .data.includeSafeArea' >/dev/null
  [[ -s "$project/previews/contact-sheet.png" ]]
  "$dsw" pack "$project" -o "$project/output/test.heic" --json | jq -e '.ok' >/dev/null
  "$dsw" inspect "$project/output/test.heic" --json > "$work/$name.json"
  jq -e '.ok and .data.width == 2560 and .data.height == 1440' "$work/$name.json" >/dev/null
  if [[ "$name" == window-cat ]]; then
    jq -e '.data | .frameCount == 8 and (.h24.timeEntries | length) == 9 and .solar == null' "$work/$name.json" >/dev/null
  else
    jq -e '.data | .frameCount == 24 and (.solar.solarEntries | length) == 24 and .h24 == null' "$work/$name.json" >/dev/null
  fi
  echo "Verified $name · both recipes · QA · contact sheet · HEIC"
done

# No live request is allowed here, even if Keychain already holds a vendor credential.
project="$work/window-cat"
preview=("$dsw" generate "$project" --frame k04 --base-url https://sample.invalid/tenant --dry-run --json)
"${preview[@]}" > "$work/plan.json"
jq -e '.ok and (.data | .dryRun and .plannedCount == 1 and .frameIDs == ["k04"] and
  .origin == "https://sample.invalid" and .imageKinds == ["existingFrame","anchor","previousFrame"] and
  .inputFiles == ["frames/k01.jpg","frames/k03.jpg","frames/k04.jpg"])' "$work/plan.json" >/dev/null
plan="$(jq -er '.data.planID' "$work/plan.json")"
"${preview[@]}" --expect-plan "$plan" | jq -e '.ok' >/dev/null
cp "$project/frames/k05.jpg" "$project/frames/k03.jpg"
if "${preview[@]}" --expect-plan "$plan" > "$work/rejected.json"; then
  echo 'Changed reference accepted unexpectedly' >&2
  exit 1
fi
jq -e '.ok == false and .error.code == "PLAN_CHANGED"' "$work/rejected.json" >/dev/null
echo 'Verified offline drawing preview and changed-input rejection'

# A typo in an output path must not destroy the working recipe or add an active frame.
cp "$project/project.json" "$work/working-copy.json"
if "$dsw" preview "$project" --frame k01 -o "$project/project.json" --json > "$work/bad-preview.json"; then
  echo 'Preview replaced the recipe' >&2
  exit 1
fi
jq -e '.ok == false and .error.code == "INVALID_PREVIEW_DESTINATION"' "$work/bad-preview.json" >/dev/null
if "$dsw" preview "$project" --contact-sheet -o "$project/frames/k01.png" --json > "$work/bad-frame.json"; then
  echo 'Preview wrote to the active frame directory' >&2
  exit 1
fi
[[ ! -e "$project/frames/k01.png" ]]
if "$dsw" export-recipe "$project" -o "$project/project.json" --json > "$work/bad-export.json"; then
  echo 'Share command replaced the working copy' >&2
  exit 1
fi
jq -e '.ok == false and .error.code == "INVALID_RECIPE_DESTINATION"' "$work/bad-export.json" >/dev/null
cmp "$project/project.json" "$work/working-copy.json"
"$dsw" export-recipe "$project" -o "$work/story.json" --json | jq -e '.ok' >/dev/null
cmp "$project/project.json" "$work/working-copy.json"
jq -e '.schemaVersion == 1 and (has("providers") or has("references") | not)' "$work/story.json" >/dev/null
echo 'Verified preservation of the working recipe and artwork'
