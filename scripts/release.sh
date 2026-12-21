#!/bin/zsh
# Builds a release of Tether: archive → Developer ID export → notarize + staple the app → DMG → sign, notarize + staple
# the DMG. The same script runs locally and in GitHub Actions (M10 plan, key decision 1), so CI only sets up secrets.
#
# Usage: scripts/release.sh <version> [build-number]
#   version       must equal MARKETING_VERSION in the Xcode project, e.g. 0.1.0 (a tag v0.1.0 passes "0.1.0")
#   build-number  CFBundleVersion, which Sparkle compares; must only go up. Default: 1 (local test builds).
#
# Notarization credentials, one of:
#   NOTARY_PROFILE=tether-notary                         a keychain profile from `notarytool store-credentials` (local)
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER        an App Store Connect API key file and its IDs (CI)
# Optional: SKIP_NOTARIZE=1 builds and signs but doesn't notarize (fast local check of everything else).
#
# Output: build/release/Tether-<version>.dmg (signed, notarized, stapled) and build/release/Tether.app.
set -euo pipefail

version=${1:?usage: scripts/release.sh <version> [build-number]}
build_number=${2:-1}
root=${0:A:h:h}
out="$root/build/release"
project="$root/Tether/Tether.xcodeproj"
identity="Developer ID Application"

step() { print -P "%B==> $*%b"; }
fail() { print -u2 "error: $*"; exit 1; }

# Decision 5: the tag decides the version, and the project has to agree, so a release can't ship with a stale number.
project_version=$(xcodebuild -project "$project" -scheme Tether -configuration Release -showBuildSettings 2>/dev/null \
  | awk -F' = ' '/ MARKETING_VERSION /{print $2; exit}')
[[ "$project_version" == "$version" ]] || fail "version $version doesn't match MARKETING_VERSION $project_version"
[[ "$build_number" == <-> ]] || fail "build number must be a whole number, got $build_number"

notary_args=()
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  notary_args=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
  notary_args=(--key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER:?}")
elif [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  fail "set NOTARY_PROFILE, or NOTARY_KEY_PATH/NOTARY_KEY_ID/NOTARY_ISSUER, or SKIP_NOTARIZE=1"
fi

notarize() {  # notarize <file>: upload, wait for Apple's verdict, and print the log if it's rejected
  local file=$1 result id
  result=$(xcrun notarytool submit "$file" "${notary_args[@]}" --wait --output-format json)
  id=$(print -r -- "$result" | plutil -extract id raw -)
  if [[ $(print -r -- "$result" | plutil -extract status raw -) != Accepted ]]; then
    xcrun notarytool log "$id" "${notary_args[@]}" >&2 || true
    fail "notarization of ${file:t} was not accepted (submission $id)"
  fi
  print "accepted: ${file:t} ($id)"
}

rm -rf "$out" && mkdir -p "$out"

step "Archive $version ($build_number)"
xcodebuild -project "$project" -scheme Tether -configuration Release -destination 'generic/platform=macOS' \
  -archivePath "$out/Tether.xcarchive" CURRENT_PROJECT_VERSION="$build_number" archive -quiet

step "Export with Developer ID"
xcodebuild -exportArchive -archivePath "$out/Tether.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist "$root/scripts/ExportOptions.plist" -quiet
app="$out/Tether.app"
mv "$out/export/Tether.app" "$app"

step "Check signatures"
codesign --verify --strict --deep "$app"
for binary in "$app" "$app/Contents/Helpers/tether-hook"; do
  info=$(codesign -dvv "$binary" 2>&1)
  [[ "$info" == *"Authority=$identity"* ]] || fail "${binary:t} isn't signed with $identity"
  [[ "$info" == *"flags=0x10000(runtime)"* ]] || fail "${binary:t} doesn't have the hardened runtime"
  [[ "$info" == *"Timestamp="* ]] || fail "${binary:t} has no secure timestamp"
done
codesign -d --entitlements - "$app" 2>/dev/null | grep -q get-task-allow && fail "release build has get-task-allow"

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Notarize the app"
  ditto -c -k --keepParent "$app" "$out/Tether-notarize.zip"
  notarize "$out/Tether-notarize.zip"
  rm "$out/Tether-notarize.zip"
  xcrun stapler staple "$app"
fi

step "Build the DMG"
dmg="$out/Tether-$version.dmg"
staging="$out/dmg"
mkdir -p "$staging"
ditto "$app" "$staging/Tether.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname Tether -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg" -quiet
rm -rf "$staging"
codesign --sign "$identity" --timestamp "$dmg"

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Notarize the DMG"
  notarize "$dmg"
  xcrun stapler staple "$dmg"

  step "Gatekeeper"
  spctl -a -vv "$app" 2>&1
  spctl -a -vv -t open --context context:primary-signature "$dmg" 2>&1
fi

rm -rf "$out/export" "$out/Tether.xcarchive"
step "Done: $dmg"
