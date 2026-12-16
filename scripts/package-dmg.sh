#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./scripts/package-dmg.sh --output-dir DIR [--with-cli] [--developer-id "Developer ID Application: ..."]

Builds a universal macOS DMG. The default uses ad hoc signatures for local testing.
An explicit Developer ID Application identity produces a pending-notarization DMG.
See docs/DISTRIBUTION.md for the separate notarization and verification steps.
EOF
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

verify_universal() {
  xcrun lipo "$1" -verify_arch arm64
  xcrun lipo "$1" -verify_arch x86_64
}

output_dir=""
with_cli=false
developer_id=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-dir)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail "--output-dir requires a path."
      output_dir="$2"
      shift 2
      ;;
    --with-cli)
      with_cli=true
      shift
      ;;
    --developer-id)
      [[ $# -ge 2 && "$2" == "Developer ID Application: "?* ]] || fail "Specify the full Developer ID Application identity."
      developer_id="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      fail "Unknown option $1."
      ;;
  esac
done

[[ -n "$output_dir" ]] || fail "Specify an output directory with --output-dir."
[[ "$(uname -s)" == Darwin ]] || fail "This script requires macOS."
command -v xcodegen >/dev/null || fail "Install XcodeGen before packaging."
sdk_version="$(xcrun --sdk macosx --show-sdk-version)" || fail "Select a full Xcode installation."
[[ "${sdk_version%%.*}" -ge 26 ]] || fail "The app requires Xcode with the macOS 26 SDK or later."
root_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
mkdir -p -- "$output_dir"
output_dir="$(cd -- "$output_dir" && pwd -P)"

work_dir="$(mktemp -d /tmp/dsw-package.XXXXXX)"
work_dir="$(cd "$work_dir" && pwd -P)"
delivery_dir=""
mount_path="$work_dir/mounted"
mounted=false
cleanup() {
  if [[ "$mounted" == true ]]; then
    if ! hdiutil detach "$mount_path" >/dev/null; then
      printf 'Temporary disk image is still mounted at %s\n' "$mount_path" >&2
      return 1
    fi
  fi
  find "$work_dir" -depth -delete
  if [[ -n "$delivery_dir" ]]; then
    find "$delivery_dir" -depth -delete
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

source_dir="$work_dir/source"
stage="$work_dir/disk"
app_name="Dynamic Story Wallpaper.app"
app="$stage/$app_name"
mkdir -p "$source_dir" "$stage" "$mount_path"
# App resource folders may contain local drafts. Only copy files known to Git.
git -C "$root_dir" ls-files -z -- Package.swift Sources Tests App/project.yml \
  App/Sources App/Resources templates LICENSE > "$work_dir/build-inputs"
while IFS= read -r -d '' input; do
  source_file="$root_dir/$input"
  [[ -f "$source_file" && ! -L "$source_file" ]] || fail "Build input must be a regular file: $input."
  source_parent="$(cd "$(dirname "$source_file")" && pwd -P)"
  [[ "$source_parent" == "$(dirname "$source_file")" ]] || fail "Build input has a symbolic parent: $input."
  mkdir -p "$source_dir/$(dirname "$input")"
  cp -X "$source_file" "$source_dir/$input"
done < "$work_dir/build-inputs"
[[ -f "$source_dir/Package.swift" && -f "$source_dir/App/project.yml" ]] || fail "Run from a Git checkout."

xcodegen generate --spec "$source_dir/App/project.yml"
xcodebuild \
  -project "$source_dir/App/DynamicStoryWallpaper.xcodeproj" \
  -scheme DynamicStoryWallpaper -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$work_dir/DerivedData" \
  -disableAutomaticPackageResolution -skipPackageUpdates -quiet \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
  "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map $source_dir=." build
ditto --norsrc --noextattr --noqtn "$work_dir/DerivedData/Build/Products/Release/$app_name" "$app"

plist="$app/Contents/Info.plist"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Unexpected application version."
[[ "$build" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "Unexpected application build number."
app_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")"

variant=local-test
identity=-
timestamp=--timestamp=none
install_note_en="Local-test build with ad hoc signatures. Use on the Mac that built it."
install_note_zh="本机测试版，使用临时签名。请在构建此安装包的 Mac 上使用。"
if [[ -n "$developer_id" ]]; then
  variant=developer-id-pending
  identity="$developer_id"
  timestamp=--timestamp
  install_note_en="Developer ID distribution build. Use the verified, notarized DMG."
  install_note_zh="Developer ID 分发版。请使用已完成公证并通过验证的安装包。"
fi
base_name="Dynamic-Story-Wallpaper-$version-macOS-universal-$variant"
volume_name="DSW $version"
if [[ "$variant" == local-test ]]; then
  volume_name="$volume_name Local Test"
fi
for name in "$base_name.dmg" "$base_name.dmg.sha256"; do
  [[ ! -e "$output_dir/$name" && ! -L "$output_dir/$name" ]] || fail "Output already exists: $name."
done

xcrun strip -S "$app/Contents/MacOS/$app_executable"
verify_universal "$app/Contents/MacOS/$app_executable"
codesign --force --sign "$identity" "$timestamp" --options runtime \
  --entitlements "$source_dir/App/DynamicStoryWallpaper.entitlements" "$app"

if [[ "$with_cli" == true ]]; then
  cli_build=(xcrun swift build --package-path "$source_dir" --scratch-path "$work_dir/SwiftPM"
    --configuration release --arch arm64 --arch x86_64 --disable-automatic-resolution
    -Xswiftc -file-prefix-map -Xswiftc "$source_dir=.")
  "${cli_build[@]}" --product dsw
  cli_bin_dir="$("${cli_build[@]}" --show-bin-path)"
  mkdir "$stage/CLI"
  install -m 755 "$cli_bin_dir/dsw" "$stage/CLI/dsw"
  xcrun strip -S "$stage/CLI/dsw"
  verify_universal "$stage/CLI/dsw"
  codesign --force --sign "$identity" "$timestamp" --options runtime "$stage/CLI/dsw"
fi

ln -s /Applications "$stage/Applications"
cp "$source_dir/LICENSE" "$stage/LICENSE.txt"
cp "$source_dir/templates/NOTICE.md" "$stage/Sample-Assets-NOTICE.md"
cat > "$stage/Install - 安装.txt" <<EOF
Dynamic Story Wallpaper $version ($build) · macOS 14+ · Apple silicon / Intel

$install_note_zh
将「Dynamic Story Wallpaper.app」拖到「Applications」快捷方式，再从应用程序文件夹打开。
可在应用中打开内置示例，无需配置 API 密钥。
若盘内有 CLI 文件夹，可将 dsw 复制到自己的命令目录，再运行 dsw --version。

$install_note_en
Drag Dynamic Story Wallpaper.app to the Applications shortcut, then launch it from Applications.
The built-in demo projects are available without an API key.
If the image includes a CLI folder, copy dsw to a directory of your choice and run dsw --version.
EOF

delivery_dir="$(mktemp -d "$output_dir/.dsw-package.XXXXXX")"
dmg_name="$base_name.dmg"
dmg="$delivery_dir/$dmg_name"
hdiutil create -quiet -srcfolder "$stage" -volname "$volume_name" -fs HFS+ -format UDZO "$dmg"
codesign --sign "$identity" "$timestamp" "$dmg"
codesign --verify --strict --verbose=2 "$dmg"
hdiutil verify "$dmg"
hdiutil attach -readonly -nobrowse -mountpoint "$mount_path" "$dmg"
mounted=true
codesign --verify --deep --strict --verbose=2 "$mount_path/$app_name"
resources="$mount_path/$app_name/Contents/Resources"
[[ -s "$resources/AppIcon.icns" ]] || fail "App icon missing from packaged app."
cmp "$source_dir/LICENSE" "$resources/LICENSE"
cmp "$source_dir/LICENSE" "$mount_path/LICENSE.txt"
cmp "$source_dir/templates/NOTICE.md" "$mount_path/Sample-Assets-NOTICE.md"
for template in window-cat five-elements; do
  [[ -s "$resources/templates/$template/project.json" && -s "$resources/templates/$template/project.en.json" ]] \
    || fail "Missing localized sample recipe for $template."
done
diff -r "$source_dir/templates" "$resources/templates"
[[ "$(readlink "$mount_path/Applications")" == /Applications ]] || fail "Applications shortcut is missing."
if [[ "$with_cli" == true ]]; then
  codesign --verify --strict --verbose=2 "$mount_path/CLI/dsw"
  "$mount_path/CLI/dsw" --version
  for template in window-cat five-elements; do
    "$mount_path/CLI/dsw" validate "$resources/templates/$template" --json > "$work_dir/$template.json"
    /usr/bin/plutil -extract data.issues json -o - "$work_dir/$template.json" | grep -Fqx '[]' \
      || fail "The bundled $template example has validation warnings."
  done
fi
hdiutil detach "$mount_path"
mounted=false

if [[ "$variant" == local-test ]]; then
  (
    cd "$delivery_dir"
    shasum -a 256 "$dmg_name" > "$dmg_name.sha256"
    shasum -a 256 -c "$dmg_name.sha256"
  )
fi
ln -h "$dmg" "$output_dir/$dmg_name"
if [[ "$variant" == local-test ]]; then
  ln -h "$dmg.sha256" "$output_dir/$dmg_name.sha256"
  printf 'Local-test DMG and SHA-256:\n%s\n%s\n' "$output_dir/$dmg_name" "$output_dir/$dmg_name.sha256"
else
  printf 'Developer ID DMG pending notarization:\n%s\n' "$output_dir/$dmg_name"
fi
