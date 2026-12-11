#!/usr/bin/env bash
# Build Luno.app (Release, universal) and package it as a drag to install DMG.
#
# Usage, from the repo root:
#   bash scripts/make-dmg.sh                       # build and package
#   bash scripts/make-dmg.sh --team ABCDE12345     # force a signing team
#   bash scripts/make-dmg.sh --notarize luno-notary  # also notarize (needs Developer ID)
#   bash scripts/make-dmg.sh --app path/to/Luno.app  # package an app you already built
#
# Signing is picked automatically:
#   Developer ID Application cert found -> signed for distribution, can be notarized
#   Apple Development cert found        -> signed, but other Macs need "Open Anyway"
#   nothing found                       -> ad hoc signed, other Macs need "Open Anyway"
#
# One time notarization setup (only with a paid Apple Developer account):
#   xcrun notarytool store-credentials luno-notary --apple-id YOU@EXAMPLE.COM --team-id ABCDE12345
#
# Output: releases/Luno-<version>.dmg   (releases/ is gitignored)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

TEAM_ID="${LUNO_TEAM_ID:-}"
NOTARY_PROFILE="${LUNO_NOTARY_PROFILE:-}"
APP_OVERRIDE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --team) TEAM_ID="$2"; shift 2 ;;
    --notarize) NOTARY_PROFILE="$2"; shift 2 ;;
    --app) APP_OVERRIDE="$2"; shift 2 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

step() { printf "\n\033[1m==> %s\033[0m\n" "$*"; }
warn() { printf "\033[33mwarning:\033[0m %s\n" "$*"; }
die()  { printf "\033[31merror:\033[0m %s\n" "$*" >&2; exit 1; }

[[ "$(uname)" == "Darwin" ]] || die "Run this on a Mac."
command -v xcodebuild >/dev/null || die "xcodebuild not found. Install Xcode and run: sudo xcode-select -s /Applications/Xcode.app"

WORK="$ROOT/releases/.work"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
cleanup_work() {
  # Remove stray app copies so they can't claim luno:// links or confuse permission grants.
  if [[ -d "$WORK" ]]; then
    while IFS= read -r app; do "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true; done < <(find "$WORK" -maxdepth 6 -type d -name "*.app" 2>/dev/null)
    rm -rf "$WORK"
  fi
}
rm -rf "$WORK"; mkdir -p "$WORK"
trap 'warn "Stopped. Build log: $WORK/build.log"' ERR

# ---------------------------------------------------------------- preflight
step "Checking the project"
BRANCH="$(git branch --show-current 2>/dev/null || echo unknown)"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
echo "Branch $BRANCH at $COMMIT"
[[ -z "$(git status --porcelain 2>/dev/null)" ]] || warn "You have uncommitted changes. They will be in this build."
WORKER_URL="$(/usr/libexec/PlistBuddy -c 'Print :LunoBackendBaseURL' Luno/Info.plist 2>/dev/null || true)"
if [[ -z "$WORKER_URL" ]]; then
  warn "LunoBackendBaseURL is empty in Luno/Info.plist. Sign in, Sarvam voice and the Worker brains won't work in this build."
else
  echo "Worker: $WORKER_URL"
fi

# ---------------------------------------------------------------- signing
step "Picking a signing identity"
IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
DEVID="$(printf '%s\n' "$IDENTITIES" | grep -o '"Developer ID Application:[^"]*"' | head -1 | tr -d '"' || true)"
APPLEDEV="$(printf '%s\n' "$IDENTITIES" | grep -o '"Apple Development:[^"]*"' | head -1 | tr -d '"' || true)"
team_from_cert() {
  security find-certificate -c "$1" -p 2>/dev/null \
    | openssl x509 -noout -subject -nameopt multiline 2>/dev/null \
    | awk -F' = ' '/organizationalUnitName/{print $2; exit}' || true
}
if [[ -n "$DEVID" ]]; then
  MODE="developer-id"
  [[ -n "$TEAM_ID" ]] || TEAM_ID="$(team_from_cert "$DEVID")"
  echo "Using $DEVID"
elif [[ -n "$APPLEDEV" || -n "$TEAM_ID" ]]; then
  MODE="development"
  [[ -n "$TEAM_ID" ]] || TEAM_ID="$(team_from_cert "$APPLEDEV")"
  echo "Using ${APPLEDEV:-team $TEAM_ID} (fine for you and testers, not notarizable)"
else
  MODE="adhoc"
  echo "No signing certificate found. Building ad hoc signed."
fi
if [[ -n "$NOTARY_PROFILE" && "$MODE" != "developer-id" ]]; then
  warn "Notarization needs a Developer ID Application certificate. Skipping notarization."
  NOTARY_PROFILE=""
fi

# ---------------------------------------------------------------- build
if [[ -n "$APP_OVERRIDE" ]]; then
  [[ -d "$APP_OVERRIDE" ]] || die "No app at $APP_OVERRIDE"
  APP="$APP_OVERRIDE"
  step "Packaging the app you passed: $APP"
else
  step "Archiving Luno (Release, Apple silicon and Intel). This takes a few minutes."
  ARGS=(-project Luno.xcodeproj -scheme Luno -configuration Release
        -destination 'generic/platform=macOS'
        -archivePath "$WORK/Luno.xcarchive"
        -derivedDataPath "$WORK/DerivedData")
  case "$MODE" in
    developer-id|development)
      [[ -n "$TEAM_ID" ]] || die "Couldn't work out your team id. Run again with --team YOURTEAMID (Xcode > Settings > Accounts)."
      ARGS+=(DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates) ;;
    adhoc)
      ARGS+=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=) ;;
  esac
  if ! xcodebuild "${ARGS[@]}" archive >"$WORK/build.log" 2>&1; then
    grep -E "error:|BUILD FAILED|ARCHIVE FAILED" "$WORK/build.log" | tail -20 || tail -40 "$WORK/build.log"
    die "Archive failed. Full log: $WORK/build.log"
  fi

  if [[ "$MODE" == "developer-id" ]]; then
    step "Exporting with Developer ID"
    cat >"$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>destination</key><string>export</string>
</dict></plist>
PLIST
    if ! xcodebuild -exportArchive -archivePath "$WORK/Luno.xcarchive" -exportPath "$WORK/export" \
         -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates >>"$WORK/build.log" 2>&1; then
      tail -30 "$WORK/build.log"; die "Export failed. Full log: $WORK/build.log"
    fi
    APP="$WORK/export/Luno.app"
  else
    APP="$WORK/Luno.xcarchive/Products/Applications/Luno.app"
  fi
fi
[[ -d "$APP" ]] || die "Built app not found at $APP"

# ---------------------------------------------------------------- verify app
step "Checking the app signature"
codesign --verify --deep --strict "$APP" || die "The app's signature is broken."
codesign -dv "$APP" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier|Runtime)" | head -6 || true
lipo -archs "$APP/Contents/MacOS/Luno" 2>/dev/null | sed 's/^/Architectures: /' || true
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILDNUM="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
echo "Version $VERSION ($BUILDNUM)"

# ---------------------------------------------------------------- dmg
step "Making the DMG"
STAGE="$WORK/dmg"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/Luno.app"
ln -s /Applications "$STAGE/Applications"
BG1="$ROOT/scripts/dmg/background.png"; BG2="$ROOT/scripts/dmg/background@2x.png"
if [[ -f "$BG1" && -f "$BG2" ]]; then
  tiffutil -cathidpicheck "$BG1" "$BG2" -out "$STAGE/.background/background.tiff" >/dev/null 2>&1 \
    || cp "$BG1" "$STAGE/.background/background.tiff"
else
  warn "scripts/dmg/background*.png missing. The DMG window will be plain."
fi

RW="$WORK/Luno-rw.dmg"
SIZE_MB=$(( $(du -sm "$STAGE" | cut -f1) + 60 ))
hdiutil create -srcfolder "$STAGE" -volname "Luno" -fs HFS+ -format UDRW -size "${SIZE_MB}m" -ov -quiet "$RW"

ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW")"
DEVICE="$(printf '%s\n' "$ATTACH_OUT" | awk '/Apple_HFS/{print $1; exit}')"
MOUNT="$(printf '%s\n' "$ATTACH_OUT" | grep -o '/Volumes/.*' | head -1)"
VOLNAME="$(basename "$MOUNT")"
[[ -n "$DEVICE" && -d "$MOUNT" ]] || die "Couldn't mount the temporary DMG."

ICNS="$(find "$APP/Contents/Resources" -maxdepth 1 -name '*.icns' | head -1 || true)"
if [[ -n "$ICNS" ]] && command -v SetFile >/dev/null; then
  cp "$ICNS" "$MOUNT/.VolumeIcon.icns"; SetFile -a C "$MOUNT" || true
fi

if [[ -f "$STAGE/.background/background.tiff" ]]; then
  echo "Styling the window (macOS may ask to let Terminal control Finder: allow it)"
  if ! osascript <<OSA >/dev/null 2>&1
tell application "Finder"
  tell disk "$VOLNAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 560}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 128
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "Luno.app" of container window to {170, 200}
    set position of item "Applications" of container window to {490, 200}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
OSA
  then
    warn "Couldn't style the window (Finder automation blocked). The DMG still works, it just looks plain."
  fi
fi

chmod -Rf go-w "$MOUNT" 2>/dev/null || true
sync
hdiutil detach "$DEVICE" -quiet || { sleep 2; hdiutil detach "$DEVICE" -force -quiet; }

mkdir -p "$ROOT/releases"
OUT="$ROOT/releases/Luno-$VERSION.dmg"
rm -f "$OUT"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" -quiet

if [[ "$MODE" == "developer-id" ]]; then
  step "Signing the DMG"
  codesign --sign "$DEVID" --timestamp "$OUT"
fi

# ---------------------------------------------------------------- notarize
if [[ -n "$NOTARY_PROFILE" ]]; then
  step "Notarizing with Apple (usually 2 to 10 minutes)"
  xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$WORK/notary.log"
  grep -q "status: Accepted" "$WORK/notary.log" || die "Notarization was not accepted. Run: xcrun notarytool log <submission id> --keychain-profile $NOTARY_PROFILE"
  xcrun stapler staple "$OUT"
  spctl -a -t open --context context:primary-signature -v "$OUT" || warn "Gatekeeper check didn't pass."
fi

trap - ERR
cleanup_work

# ---------------------------------------------------------------- summary
step "Done"
echo "DMG:     $OUT"
echo "Size:    $(du -h "$OUT" | cut -f1)"
echo "SHA256:  $(shasum -a 256 "$OUT" | cut -d' ' -f1)"
echo "Built:   $BRANCH at $COMMIT, signing: $MODE"
case "$MODE" in
  developer-id)
    if [[ -n "$NOTARY_PROFILE" ]]; then echo "Notarized and stapled. Opens on any Mac without warnings."
    else echo "Signed but not notarized. Other Macs will warn. Rerun with --notarize <profile>."; fi ;;
  *)
    echo "Not notarized. On another Mac: open the DMG, drag Luno to Applications, try to open it,"
    echo "then System Settings > Privacy & Security > Open Anyway." ;;
esac
open -R "$OUT" 2>/dev/null || true
