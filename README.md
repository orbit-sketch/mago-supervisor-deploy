# Xcode Cloud build branch

Apple's Xcode Cloud builds the iPhone app from this branch. It holds build scripts only, never app source.

1. The `build-ios.yml` workflow (branch `ios`) commits `job.env` here: the source commit, the build profile and the
   file name to deliver.
2. That push starts the "Release" workflow of the app in App Store Connect.
3. `src/ios/ci_scripts/ci_post_clone.sh` fetches the private source with a read-only key, generates the Xcode
   project and turns on Apple-managed signing. Xcode Cloud archives and signs it.
4. `src/ios/ci_scripts/ci_post_xcodebuild.sh` checks the app (right app, iOS 27 SDK or newer, scene life cycle) and
   puts it in the private build storage, where the release pipeline picks it up.

Keys are secret variables of the Xcode Cloud workflow. The build log is in App Store Connect, not here.
