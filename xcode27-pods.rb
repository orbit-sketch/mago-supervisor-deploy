# xcode27-pods.rb: two adjustments to the generated library project (Pods) for Xcode 27.
# 1. Xcode 27 builds for iOS 15 and newer only. Some libraries still ask for an older minimum; raise those to the
#    app's own minimum (the app never runs on anything older anyway).
# 2. Expo 56 builds ExpoModulesJSI in a script. For a step that only printed warnings, Xcode 27 writes "error: the
#    following command failed with exit code 0", and that line alone fails the outer build. Relabel only that line.
version = ->(text) { Gem::Version.new(text) }
app = File.read(Dir['ios/*.xcodeproj/project.pbxproj'].fetch(0))
minimum = app.scan(/IPHONEOS_DEPLOYMENT_TARGET = "?([\d.]+)"?;/).flatten.max_by(&version) || '15.1'
file = 'ios/Pods/Pods.xcodeproj/project.pbxproj'
raised = 0
text = File.read(file).gsub(/IPHONEOS_DEPLOYMENT_TARGET = "?([\d.]+)"?;/) do |line|
  next line unless version.($1) < version.(minimum)
  raised += 1
  "IPHONEOS_DEPLOYMENT_TARGET = #{minimum};"
end
quiet = 0
text = text.gsub(/shellScript = "(\\"\$\{PODS_TARGET_SRCROOT\}\/scripts\/build-xcframework\.sh\\")(?:\\n)?";/) do
  quiet += 1
  script = $1
  %q(shellScript = "set -o pipefail\n) + script +
    %q( 2>&1 | sed 's/^error: the following command failed with exit code 0/note: warnings only, exit code 0/'\n";)
end
File.write(file, text)
puts "minimum iOS #{minimum}: raised #{raised} library settings; #{quiet} helper scripts adjusted"
