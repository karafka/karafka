# frozen_string_literal: true

# Karafka console in a non-Rails app with irb in the Gemfile should start with the app booted,
# reload! should restart the session, and the console should also start when the app path
# contains a space or special characters.

require "fileutils"
require "open3"

# Runs a command in the given (scenario) directory
# @param cmd [String]
# @param stdin [String]
# @param dir [String] directory to run the command in
# @return [Array<String, Integer>] combined output and exit code
def run(cmd, stdin = "", dir = ".")
  stdout, stderr, status = Open3.capture3(cmd, stdin_data: stdin, chdir: dir)
  ["#{stdout}\n#{stderr}", status.exitstatus]
end

output, code = run("bundle exec karafka install")
raise "karafka install failed (#{code}): #{output}" unless code.zero?

output, code = run(
  "bundle exec karafka console",
  "puts \"CONSOLE_STARTED \#{Karafka::App.routes.size}\"\nexit\n"
)

raise "Expected the console to start (#{code}): #{output}" unless code.zero?
raise "Expected the app to be booted: #{output}" unless output.include?("CONSOLE_STARTED 1")
raise "Expected no irb hint: #{output}" if output.include?("needs the irb gem")

# Marks every boot of the app, so a restart can be counted
File.write("karafka.rb", "\nputs \"APP_BOOTED\"\n", mode: "a")

output, code = run("bundle exec karafka console", "reload!\n")

raise "Expected the console to start (#{code}): #{output}" unless code.zero?
raise "Expected reload! to restart the console: #{output}" unless output.scan("APP_BOOTED").size == 2

# The console should start also when the app path contains a space or special characters,
# with nothing in the path interpreted
["my app", "app $(touch marker)"].each do |dir|
  Dir.mkdir(dir)
  FileUtils.cp("Gemfile", dir)

  output, code = run("bundle exec karafka install", "", dir)
  raise "karafka install failed in #{dir} (#{code}): #{output}" unless code.zero?

  output, code = run("bundle exec karafka console", "puts \"CONSOLE_STARTED\"\nexit\n", dir)
  raise "Expected the console to start from #{dir} (#{code}): #{output}" unless code.zero?
  raise "Expected the app to be booted from #{dir}: #{output}" unless output.include?("CONSOLE_STARTED")
end

raise "Expected nothing in the path to run" if File.exist?("app $(touch marker)/marker")
