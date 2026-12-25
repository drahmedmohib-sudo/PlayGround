#!/usr/bin/env bash
set -Eeuo pipefail

# Time every external setup/build/serve command while leaving the server in foreground.
timed() { /usr/bin/time -p "$@"; }
PROJECT_DIR="$(timed realpath "$(dirname "${BASH_SOURCE[0]}")")"
cd "$PROJECT_DIR"
PORT="${PORT:-3000}"
[[ "$PORT" =~ ^[0-9]+$ ]] && (( PORT > 0 && PORT < 65536 )) || { echo "Invalid PORT: $PORT" >&2; exit 1; }
BUILD_DIR="$PROJECT_DIR/dist"
WEB_DIR="${OPENCODE_WEB_DIR:-/home/runner/work/_temp/omgithub-web}"

# This static app has no build toolchain; npm install resolves any declared deps,
# and copying its runtime assets is the build step.
timed npm install --package-lock=false --ignore-scripts --no-audit --no-fund
timed rm -rf "$BUILD_DIR"
timed mkdir -p "$BUILD_DIR"
timed cp "$PROJECT_DIR/index.html" "$PROJECT_DIR/game.js" "$PROJECT_DIR/style.css" "$BUILD_DIR/"
timed mkdir -p "$WEB_DIR"
timed env PROJECT_DIR="$PROJECT_DIR" BUILD_DIR="$BUILD_DIR" WEB_DIR="$WEB_DIR" node -e '
  const fs = require("node:fs");
  const path = require("node:path");
  const out = path.join(process.env.WEB_DIR, "deployment-output.json");
  fs.writeFileSync(out, JSON.stringify({ project: process.env.PROJECT_DIR, directory: process.env.BUILD_DIR }));
'
echo "Serving $BUILD_DIR on 0.0.0.0:$PORT"
timed python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$BUILD_DIR"
