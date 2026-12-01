#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

SWIFT="${SWIFT:-$(command -v swift || true)}"
if [[ -z "$SWIFT" || ! -x "$SWIFT" ]]; then
  echo "Error: swift toolchain not found in PATH" >&2
  exit 1
fi

APP_NAME="MiFiBar"
VOL_NAME="${VOL_NAME:-MiFiBar}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="${APP_BUNDLE:-$DIST_DIR/${APP_NAME}.app}"
OUTPUT_DMG="${1:-$DIST_DIR/${APP_NAME}.dmg}"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "App bundle not found at $APP_BUNDLE; running scripts/package_app.sh first..."
  bash "$ROOT_DIR/scripts/package_app.sh"
fi

SETFILE_BIN="$(xcrun --find SetFile 2>/dev/null || true)"
if [[ -z "$SETFILE_BIN" && -x "/Library/Developer/CommandLineTools/usr/bin/SetFile" ]]; then
  SETFILE_BIN="/Library/Developer/CommandLineTools/usr/bin/SetFile"
fi

# Place temporary RW image in /tmp (not $HOME) so URL bookmark metadata never embeds developer home paths
WORK_DIR="$(mktemp -d "/tmp/mifibar-dmg.XXXXXX")"
DEV_NODE=""

cleanup() {
  if [[ -n "$DEV_NODE" ]]; then
    /usr/bin/hdiutil detach "$DEV_NODE" -force >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

STAGE_DIR="$WORK_DIR/stage"
MOUNT_DIR="/Volumes/${VOL_NAME}"
RW_DMG="$WORK_DIR/rw.dmg"

# Ensure no stale volume is occupying /Volumes/${VOL_NAME} before attaching
if [[ -d "$MOUNT_DIR" ]]; then
  /usr/bin/hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
fi

mkdir -p "$STAGE_DIR/.background"

echo "[1/4] Rendering Retina (1x + 2x) DMG installer background..."
BG_1X="$WORK_DIR/background.png"
BG_2X="$WORK_DIR/background@2x.png"
"$SWIFT" "$ROOT_DIR/scripts/generate_dmg_assets.swift" render-background "$BG_1X" "$BG_2X"
/usr/bin/tiffutil -cathidpicheck "$BG_1X" "$BG_2X" -out "$STAGE_DIR/.background/background.tiff" >/dev/null

echo "[2/4] Staging ${APP_NAME}.app and /Applications symlink..."
/usr/bin/ditto "$APP_BUNDLE" "$STAGE_DIR/${APP_NAME}.app"
ln -s /Applications "$STAGE_DIR/Applications"

if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"
fi

echo "[3/4] Creating HFS+ staging image and writing deterministic Finder .DS_Store..."
/usr/bin/hdiutil create \
  -volname "$VOL_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -fs HFS+ \
  -format UDRW \
  "$RW_DMG" >/dev/null

ATTACH_OUT="$(/usr/bin/hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
DEV_NODE="$(echo "$ATTACH_OUT" | awk '/^\/dev\// {print $1; exit}')"
MOUNT_DIR="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"
if [[ -z "$DEV_NODE" || -z "$MOUNT_DIR" ]]; then
  echo "Error: Failed to attach temporary RW disk image" >&2
  exit 1
fi

# Remove unintended metadata dirs if created on mount before generating .DS_Store
rm -rf "$MOUNT_DIR/.fseventsd" "$MOUNT_DIR/.Trashes" 2>/dev/null || true

"$SWIFT" "$ROOT_DIR/scripts/generate_dmg_assets.swift" write-dsstore "$MOUNT_DIR" "$VOL_NAME"

if [[ -n "$SETFILE_BIN" && -x "$SETFILE_BIN" ]]; then
  "$SETFILE_BIN" -a V "$MOUNT_DIR/.background" 2>/dev/null || true
  if [[ -f "$MOUNT_DIR/.VolumeIcon.icns" ]]; then
    "$SETFILE_BIN" -a V "$MOUNT_DIR/.VolumeIcon.icns" 2>/dev/null || true
    "$SETFILE_BIN" -a C "$MOUNT_DIR" 2>/dev/null || true
  fi
fi

sync
/usr/bin/hdiutil detach "$DEV_NODE" >/dev/null
DEV_NODE=""

echo "[4/4] Compressing final read-only UDZO disk image -> ${OUTPUT_DMG}..."
mkdir -p "$(dirname "$OUTPUT_DMG")"
rm -f "$OUTPUT_DMG"
/usr/bin/hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUTPUT_DMG" >/dev/null
/usr/bin/xattr -cr "$OUTPUT_DMG" 2>/dev/null || true

echo "Successfully created DMG: $OUTPUT_DMG ($(du -h "$OUTPUT_DMG" | awk '{print $1}'))"
