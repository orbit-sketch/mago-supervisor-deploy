#!/bin/bash
# Xcode Cloud, last step: check the signed app and put it in the private build storage.
set -euo pipefail
[ "${CI_XCODEBUILD_ACTION:-}" = archive ] || exit 0
say() { echo "[deliver] $*"; }
[ "${CI_XCODEBUILD_EXIT_CODE:-1}" = 0 ] || { say "Xcode failed, nothing to deliver"; exit 0; }
repo="$CI_PRIMARY_REPOSITORY_PATH"; source "$repo/app.env"; source "$repo/job.env"
ipa="$(find "${CI_APP_STORE_SIGNED_APP_PATH:?no App Store signed app}" -name '*.ipa' | head -1)"
[ -n "$ipa" ] || { say "no .ipa in $CI_APP_STORE_SIGNED_APP_PATH"; exit 1; }

work="$(mktemp -d)"; unzip -q "$ipa" 'Payload/*.app/Info.plist' 'Payload/*.app/embedded.mobileprovision' -d "$work"
app="$(find "$work/Payload" -maxdepth 1 -name '*.app' | head -1)"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist" 2>/dev/null || true; }
security cms -D -i "$app/embedded.mobileprovision" > "$work/profile.plist"
app_id="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$work/profile.plist")"
[ "$app_id" = "$TEAM_ID.$BUNDLE_ID" ] || { say "signed for $app_id, expected $TEAM_ID.$BUNDLE_ID"; exit 1; }
sdk="$(plist DTPlatformVersion)"
say "version $(plist CFBundleShortVersionString) build $(plist CFBundleVersion), iOS SDK $sdk, signed for $app_id"
[ "${sdk%%.*}" -ge 27 ] || { say "Apple refuses anything below the iOS 27 SDK from April 2027 (ITMS-90725)"; exit 1; }
[ -n "$(plist UIApplicationSceneManifest)" ] || { say "no scene life cycle: iOS would close this app as soon as it opens (withIosSceneLifecycle plugin, or Expo 58+)"; exit 1; }

: "${R2_ACCESS_KEY_ID:?}" "${R2_SECRET_ACCESS_KEY:?}" "${R2_ENDPOINT:?}" "${ARTIFACT_NAME:?}"
sha="$(shasum -a 256 "$ipa" | cut -d' ' -f1)"
printf '%s  app.ipa\n' "$sha" > "$work/sha256.txt"
put() { # FILE NAME
  curl -fsS --retry 4 --aws-sigv4 'aws:amz:auto:s3' --user "$R2_ACCESS_KEY_ID:$R2_SECRET_ACCESS_KEY" \
    -H "x-amz-content-sha256: $(shasum -a 256 "$1" | cut -d' ' -f1)" -T "$1" "$R2_ENDPOINT/app-builds/$APP/ios/$2"
}
put "$ipa" "$ARTIFACT_NAME"; put "$work/sha256.txt" "$ARTIFACT_NAME.sha256"
say "delivered $ARTIFACT_NAME ($(stat -f%z "$ipa") bytes, sha256 $sha)"
