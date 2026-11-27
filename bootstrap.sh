#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [ -z "${DEVELOPER_DIR:-}" ]; then
  DEVELOPER_DIR="$(xcode-select --print-path 2>/dev/null || true)"
  if [ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]; then
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  fi
fi
export DEVELOPER_DIR

for sdk in iphoneos iphonesimulator; do
  if ! xcrun --sdk "$sdk" --show-sdk-path >/dev/null; then
    printf 'Bootstrap could not find the %s SDK in %s.\n' "$sdk" "$DEVELOPER_DIR" >&2
    printf 'Install or open Xcode to finish setup, then set DEVELOPER_DIR to its Contents/Developer directory and rerun ./bootstrap.sh.\n' >&2
    exit 1
  fi
done

# All Ruby dependencies stay in this checkout; no administrator access is needed.
export GEM_HOME="$PWD/.tools/gems"
export GEM_PATH="$GEM_HOME"
if [ ! -f "$GEM_HOME/bin/bundle" ]; then
  gem install bundler -v 2.4.22 --install-dir "$GEM_HOME" --no-document
fi
ruby "$GEM_HOME/bin/bundle" config set --local path .tools/bundle
ruby "$GEM_HOME/bin/bundle" config set --local force_ruby_platform true
ruby "$GEM_HOME/bin/bundle" install
ruby scripts/pod.rb install
python3 scripts/prepare-legacy-pods.py
python3 scripts/build-fuego.py
if [ ! -f Keys.h ]; then
  cp Keys.h.example Keys.h
fi
