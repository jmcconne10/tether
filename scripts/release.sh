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
# Sparkle's private key (signs the update and the feed, ADR 0007): SPARKLE_PRIVATE_KEY (CI secret); without it,
#   generate_appcast reads the key from the login Keychain (the owner's Mac).
# Optional: SKIP_NOTARIZE=1 builds and signs but doesn't notarize (fast local check of everything else).
#           DOWNLOAD_URL_PREFIX overrides where the appcast says the DMG is (local update tests, M10 plan step 5).
#
# Output in build/release/: Tether-<version>.dmg (signed, notarized, stapled), appcast.xml (signed), Tether.app.
set -euo pipefail

version=${1:?usage: scripts/release.sh <version> [build-number]}
build_number=${2:-1}
root=${0:A:h:h}
out="$root/build/release"
project="$root/Tether/Tether.xcodeproj"
# Outside $out so Sparkle isn't downloaded again on every run, and at a known path so its tools can be found.
packages="$root/build/packages"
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
  -archivePath "$out/Tether.xcarchive" -clonedSourcePackagesDirPath "$packages" \
  CURRENT_PROJECT_VERSION="$build_number" archive -quiet

step "Export with Developer ID"
xcodebuild -exportArchive -archivePath "$out/Tether.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist "$root/scripts/ExportOptions.plist" -quiet
app="$out/Tether.app"
mv "$out/export/Tether.app" "$app"

step "Check signatures"
codesign --verify --strict --deep "$app"
for binary in "$app" "$app/Contents/Helpers/tether-hook" "$app/Contents/Frameworks/Sparkle.framework"; do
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
# The version in the volume name: a plain "Tether" failed with "Operation not permitted" on the owner's Mac after
# Tether had been run from /Volumes/Tether/ once (seen in M10), and versioned installer names are common anyway.
hdiutil create -volname "Tether $version" -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg" -quiet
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

step "Appcast"
# One item per feed (ADR 0007): each release's appcast.xml is uploaded next to its DMG, and installed copies read the
# latest release's. generate_appcast signs the DMG and the feed with Sparkle's key.
sparkle_bin="$packages/artifacts/sparkle/Sparkle/bin"
feed="$out/feed"
mkdir -p "$feed"
cp "$dmg" "$feed/"
appcast_args=(
  --download-url-prefix "${DOWNLOAD_URL_PREFIX:-https://github.com/jmcconne10/tether/releases/download/v$version/}"
  --full-release-notes-url "https://github.com/jmcconne10/tether/releases/tag/v$version"
  --link "https://github.com/jmcconne10/tether"
  --maximum-versions 1
  -o "$out/appcast.xml"
)
if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
  print -rn -- "$SPARKLE_PRIVATE_KEY" | "$sparkle_bin/generate_appcast" --ed-key-file - "${appcast_args[@]}" "$feed"
else
  "$sparkle_bin/generate_appcast" "${appcast_args[@]}" "$feed"
fi
grep -q 'sparkle:edSignature' "$out/appcast.xml" || fail "appcast.xml has no EdDSA signature for the DMG"
rm -rf "$feed"

rm -rf "$out/export" "$out/Tether.xcarchive"
step "Done: $dmg"
