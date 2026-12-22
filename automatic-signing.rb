# automatic-signing.rb TEAM_ID: let Xcode Cloud sign the generated project (Apple keeps the certificate).
project = Dir['ios/*.xcodeproj/project.pbxproj'].fetch(0)
text = File.read(project)
text.gsub!(/^\s*(DEVELOPMENT_TEAM|CODE_SIGN_STYLE|PROVISIONING_PROFILE_SPECIFIER) = .*;\n/, '')
count = 0
text.gsub!(/^([ \t]*)(PRODUCT_BUNDLE_IDENTIFIER = .*;\n)/) do
  indent, line = $1, $2
  count += 1
  "#{indent}CODE_SIGN_STYLE = Automatic;\n#{indent}DEVELOPMENT_TEAM = #{ARGV.fetch(0)};\n#{indent}#{line}"
end
abort 'no app target found in the project' if count.zero?
File.write(project, text)
puts "automatic signing set on #{count} build configurations"
