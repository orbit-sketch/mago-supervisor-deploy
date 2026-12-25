#!/bin/bash
# Xcode Cloud, step 1: fetch the private app source for this job and generate its Xcode project.
# This repository is public and holds no app source. The job (commit to build, build profile) is in
# job.env at the top of the repository; keys come from the secret variables of the Xcode Cloud workflow.
set -euo pipefail
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 LANG=en_US.UTF-8
repo="$CI_PRIMARY_REPOSITORY_PATH"
say() { echo "[build] $*"; }
retry() { local n; for n in 1 2 3; do "$@" && return 0; say "retry $n: $1"; sleep $((n * 10)); done; return 1; }
source "$repo/app.env"; source "$repo/job.env"
: "${SOURCE_REPO:?}" "${SOURCE_REF:?}" "${PROFILE:?}" "${TEAM_ID:?}" "${SOURCE_REPO_SSH_KEY_B64:?}" "${EXPO_TOKEN:?}"

say "source $SOURCE_REPO at $SOURCE_REF, profile $PROFILE"
key="$(mktemp)"; chmod 600 "$key"; printf '%s' "$SOURCE_REPO_SSH_KEY_B64" | base64 -d > "$key"
# Xcode Cloud rewrites GitHub addresses to its own login in the global git settings; this fetch uses our key.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes -o UserKnownHostsFile=$repo/github_known_hosts -o StrictHostKeyChecking=yes"
cd "$repo/src"
git init -q .
git remote add origin "git@github.com:$SOURCE_REPO.git"
retry git fetch -q --depth 1 origin "$SOURCE_REF"
git checkout -q --force FETCH_HEAD
rm -f "$key"; unset GIT_SSH_COMMAND GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_CONFIG_NOSYSTEM SOURCE_REPO_SSH_KEY_B64
say "checked out $(git rev-parse HEAD)"

node_version=20.19.6; arch="$(uname -m)"; [ "$arch" = x86_64 ] && arch=x64
node_dir="$HOME/node"; mkdir -p "$node_dir"; name="node-v$node_version-darwin-$arch"
retry curl -fsSL -o "/tmp/$name.tar.gz" "https://nodejs.org/dist/v$node_version/$name.tar.gz"
retry curl -fsSL -o /tmp/node-sums "https://nodejs.org/dist/v$node_version/SHASUMS256.txt"
(cd /tmp && grep " $name.tar.gz\$" node-sums | shasum -a 256 -c -)
tar -xzf "/tmp/$name.tar.gz" -C "$node_dir" --strip-components 1
export PATH="$node_dir/bin:$PATH"
command -v pod >/dev/null || retry brew install cocoapods
say "node $(node -v), pod $(pod --version), $(xcodebuild -version | tr '\n' ' ')"

retry npm ci --no-audit --no-fund --loglevel=error

# The same edit the GitHub build makes: eas.json is part of the update fingerprint, so it has to be identical.
node "$repo/build-env.cjs" patch eas.json "$PROFILE"

# Build settings: Expo's stored variables first, then the profile in eas.json, which wins.
export EAS_NO_VCS=1
environment="$(node "$repo/build-env.cjs" environment eas.json "$PROFILE")"
retry npx --yes eas-cli@latest env:pull "$environment" --path /tmp/eas-stored.env --non-interactive >/dev/null
export APP_RELEASE_STAMP EXPO_PUBLIC_RELEASE_STAMP="$APP_RELEASE_STAMP"
APP_RELEASE_SOURCE_REVISION="$(git rev-parse --short HEAD)"; export APP_RELEASE_SOURCE_REVISION
(umask 077; node "$repo/build-env.cjs" exports eas.json "$PROFILE" /tmp/eas-stored.env > /tmp/build.env)
source /tmp/build.env
rm -f /tmp/eas-stored.env
say "Expo environment $environment; settings: $(sed -E 's/^export ([A-Za-z0-9_]+)=.*/\1/' /tmp/build.env | sort | tr '\n' ' ')"

mv ios/ci_scripts /tmp/ci_scripts; rm -rf ios
npx expo prebuild --platform ios --no-install
cp -R /tmp/ci_scripts ios/ci_scripts
# Xcode runs in its own process: its script phases read this file.
{ cat /tmp/build.env; echo "export NODE_BINARY=$node_dir/bin/node"; echo "export PATH=$node_dir/bin:\$PATH"; } > ios/.xcode.env.local
rm -f /tmp/build.env

ruby "$repo/automatic-signing.rb" "$TEAM_ID"
(cd ios && { pod install || { sleep 20; pod install --repo-update; }; })
ruby "$repo/xcode27-pods.rb"
[ -d "ios/$SCHEME.xcworkspace" ] || { say "expected ios/$SCHEME.xcworkspace, found: $(ls ios)"; exit 1; }
say "project ready"

# --- launch test: open the app on this Mac's simulators, keep pictures and crash reports, then stop before the archive ---
set +e
out=/tmp/shots; mkdir -p $out; exec > >(tee $out/run.txt) 2>&1
xcodebuild -version; xcrun simctl list runtimes; ls /Applications | grep -i xcode
cd ios; ws=$(ls -d *.xcworkspace | head -1)
pick() { xcrun simctl list devices available -j | python3 -c "
import json,sys,re
best=None
for rt,devs in json.load(sys.stdin)['devices'].items():
    m=re.search(r'iOS-(\d+)-(\d+)',rt)
    if not m: continue
    for x in devs:
        if x['name'].startswith('$1'):
            k=(int(m[1]),int(m[2]))
            if best is None or k>best[0]: best=(k,x['udid'],x['name'])
print(best[1] if best else ''); print(best,file=sys.stderr)"; }
phone=$(pick iPhone); pad=$(pick iPad); say "iphone $phone ipad $pad"
[ -n "$pad$phone" ] || { t=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; r=[x for x in json.load(sys.stdin)['runtimes'] if 'iOS' in x['name']]; print(r[-1]['identifier'] if r else '')"); say "runtime $t"; [ -n "$t" ] && { phone=$(xcrun simctl create p "iPhone 17" "$t"); pad=$(xcrun simctl create t "iPad Air 11-inch (M3)" "$t"); }; }
xcodebuild -workspace "$ws" -scheme "$SCHEME" -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/dd ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- PROVISIONING_PROFILE_SPECIFIER= DEVELOPMENT_TEAM= COMPILER_INDEX_STORE_ENABLE=NO > $out/build.log 2>&1
say "build exit $?"; grep -nE "error:|BUILD FAILED" -A2 $out/build.log | tail -30
app=$(ls -d /tmp/dd/Build/Products/Release-iphonesimulator/*.app | head -1)
say "SDK $(plutil -extract DTPlatformVersion raw "$app/Info.plist")"
# Ask for the update that the store build asks for: same fingerprint, same answer from the server.
if [ -n "${LAUNCH_FINGERPRINT:-}" ]; then
  cat "$app/EXUpdates.bundle/fingerprint"; echo; printf '%s' "$LAUNCH_FINGERPRINT" > "$app/EXUpdates.bundle/fingerprint"
  codesign -f -s - --preserve-metadata=entitlements,identifier,flags "$app"; say "signed again: $?"
fi
for d in "ipad $pad" "iphone $phone"; do set -- $d; [ -n "${2:-}" ] || continue
  xcrun simctl boot $2; xcrun simctl bootstatus $2 -b > /dev/null; xcrun simctl install $2 "$app"
  for n in 1 2 3 4 5 6 7 8; do
    xcrun simctl terminate $2 "$BUNDLE_ID" 2>/dev/null; sleep 1
    p=$(xcrun simctl launch --stdout=$out/$1-$n-out.txt --stderr=$out/$1-$n-err.txt $2 "$BUNDLE_ID" | sed 's/.*: //')
    for s in 1 1 2 8; do sleep $s; xcrun simctl io $2 screenshot $out/$1-$n-$s.png > /dev/null 2>&1; done
    if ps -p $p > /dev/null; then say "$1 open $n: running ($p)"; else say "$1 open $n: STOPPED ($p)"; fi
  done
  xcrun simctl spawn $2 log show --last 3m --style compact --predicate 'eventMessage CONTAINS[c] "fatal" OR eventMessage CONTAINS[c] "exception" OR subsystem == "com.facebook.react.log"' > $out/$1-log.txt 2>&1
  xcrun simctl shutdown $2
done
sleep 5; cp ~/Library/Logs/DiagnosticReports/MagoSupervisor*.ips $out/ 2>/dev/null; ls $out/*.ips
rm -f $out/build.log.gz; gzip -f $out/build.log
sleep 1; tar czf /tmp/shots.tgz -C /tmp shots
curl -fsS --retry 4 --aws-sigv4 'aws:amz:auto:s3' --user "$R2_ACCESS_KEY_ID:$R2_SECRET_ACCESS_KEY" -H "x-amz-content-sha256: $(shasum -a 256 /tmp/shots.tgz | cut -d' ' -f1)" -T /tmp/shots.tgz "$R2_ENDPOINT/app-builds/$APP/launch-test/$ARTIFACT_NAME" && say "delivered $ARTIFACT_NAME"
say "launch test done; stopping here on purpose"; exit 1
