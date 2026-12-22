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
ruby "$repo/pods-minimum-ios.rb"
[ -d "ios/$SCHEME.xcworkspace" ] || { say "expected ios/$SCHEME.xcworkspace, found: $(ls ios)"; exit 1; }
say "project ready"
