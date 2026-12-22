# pods-minimum-ios.rb: Xcode 27 builds for iOS 15 and newer only. Some libraries still ask for an older minimum;
# raise those to the app's own minimum (the app never runs on anything older anyway).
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
File.write(file, text)
puts "minimum iOS #{minimum}: raised #{raised} library settings"
