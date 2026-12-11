#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/App"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Error: xcodegen is not installed. Install it via: brew install xcodegen" >&2
  exit 1
fi

cd "$APP_DIR"
xcodegen generate
echo "Generated $APP_DIR/DynamicStoryWallpaper.xcodeproj"
