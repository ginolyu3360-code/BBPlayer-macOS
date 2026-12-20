#!/bin/zsh
set -euo pipefail
TASK_ROOT="${0:A:h:h}"
BUILD_CONFIGURATION="${1:-release}"
if [[ "$BUILD_CONFIGURATION" != release && "$BUILD_CONFIGURATION" != debug ]]; then
  print -u2 'Usage: build-app.sh [release|debug]'
  exit 2
fi
SIGNING_IDENTITY="${BBPLAYER_CODESIGN_IDENTITY:-}"
SIGNING_CONFIG="$HOME/Library/Application Support/com.bbplayer.macos-development/signing.json"
if [[ -z "$SIGNING_IDENTITY" && -f "$SIGNING_CONFIG" ]]; then
  SIGNING_IDENTITY="$(python3 -c 'import json,re,sys; value=json.load(open(sys.argv[1]))["identity_sha1"]; assert re.fullmatch(r"[0-9A-F]{40}",value), "Invalid saved signing identity"; print(value)' "$SIGNING_CONFIG")"
fi
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
if [[ "$SIGNING_IDENTITY" == - ]]; then
  print -u2 'Warning: ad-hoc signing is enabled. Rebuilt apps may request Keychain access again.'
  print -u2 'Set BBPLAYER_CODESIGN_IDENTITY to a persistent code-signing identity for subsequent builds and updates.'
fi
swift build --package-path "$TASK_ROOT" -c "$BUILD_CONFIGURATION" --product BBPlayerMac
BUILD_BIN="$(swift build --package-path "$TASK_ROOT" -c "$BUILD_CONFIGURATION" --show-bin-path)"
BUILD_APP="${BBPLAYER_MAC_BUILD_DIRECTORY:-$TASK_ROOT/build}/BBPlayer.app"
mkdir -p "$BUILD_APP/Contents/MacOS" "$BUILD_APP/Contents/Resources"
cp "$BUILD_BIN/BBPlayerMac" "$BUILD_APP/Contents/MacOS/BBPlayerMac"
cp "$TASK_ROOT/THIRD_PARTY_NOTICES.md" "$BUILD_APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
cp "$TASK_ROOT/Info.plist" "$BUILD_APP/Contents/Info.plist"
mkdir -p "$BUILD_APP/Contents/Frameworks"
ditto "$BUILD_BIN/Sparkle.framework" "$BUILD_APP/Contents/Frameworks/Sparkle.framework"
cp "$TASK_ROOT/.build/artifacts/sparkle/Sparkle/LICENSE" "$BUILD_APP/Contents/Resources/Sparkle-LICENSE.txt"
UPDATE_KEY="${BBPLAYER_MAC_UPDATE_PUBLIC_KEY:-}"
if [[ -n "$UPDATE_KEY" ]]; then
  [[ "$SIGNING_IDENTITY" != "-" ]] || { print -u2 'An update-enabled build requires persistent code signing.'; exit 2; }
  REPOSITORY_URL="$(git -C "$TASK_ROOT" remote get-url origin)"
  python3 - "$BUILD_APP/Contents/Info.plist" "$REPOSITORY_URL" "$UPDATE_KEY" "${BBPLAYER_MAC_VERSION:-}" "${BBPLAYER_MAC_BUILD:-}" <<'PYTHON'
import base64
import plistlib
import re
import sys
from pathlib import Path

info_path, origin, public_key, version, build = sys.argv[1:]
repository = re.fullmatch(r"(?:https://github\.com/|git@github\.com:)([a-zA-Z0-9-]+/BBPlayer-macOS)(?:\.git)?", origin)
if repository is None or len(base64.b64decode(public_key, validate=True)) != 32:
    raise SystemExit("Invalid update repository or Sparkle public key.")
if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not re.fullmatch(r"[1-9]\d*", build):
    raise SystemExit("Set BBPLAYER_MAC_VERSION and BBPLAYER_MAC_BUILD for an update-enabled build.")
path = Path(info_path)
info = plistlib.loads(path.read_bytes())
info["CFBundleShortVersionString"] = version
info["CFBundleVersion"] = build
info["SUFeedURL"] = f"https://github.com/{repository[1]}/releases/latest/download/bbplayer-macos-appcast.xml"
info["SUPublicEDKey"] = public_key
path.write_bytes(plistlib.dumps(info))
PYTHON
fi
for RESOURCE_BUNDLE in "$BUILD_BIN"/*.bundle(N); do
  ditto "$RESOURCE_BUNDLE" "$BUILD_APP/Contents/Resources/${RESOURCE_BUNDLE:t}"
done
codesign --force --deep --identifier com.bbplayer.macos --sign "$SIGNING_IDENTITY" "$BUILD_APP"
codesign --verify --deep --strict "$BUILD_APP"
print "$BUILD_APP"
du -sh "$BUILD_APP"
