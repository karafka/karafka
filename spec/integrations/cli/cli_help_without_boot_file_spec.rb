# frozen_string_literal: true

# Karafka must print the list of commands for `help`, `--help`, `-h` and the bare command even
# when there is no boot file. Commands that need a configured application still require one.

require "open3"

# Runs bin/karafka with no boot file present
# @param args [Array<String>] arguments to pass to the CLI
# @return [Array<String, Integer>] combined stdout and stderr and the process exit code
def run_karafka(*args)
  stdout, stderr, status = Open3.capture3(
    { "KARAFKA_BOOT_FILE" => "/nonexistent/karafka.rb" },
    "bundle", "exec", "ruby", "#{Karafka.gem_root}/bin/karafka", *args
  )

  ["#{stdout}#{stderr}", status.exitstatus]
end

[
  [], %w[help], %w[--help], %w[-h], %w[help --help], %w[help --bogus], %w[help server],
  %w[--help server]
].each do |args|
  output, code = run_karafka(*args)

  assert_equal(0, code, "expected `karafka #{args.join(" ")}` to exit 0: #{output}")
  assert(output.include?("Karafka commands:"), "expected the command list: #{output}")
  assert(output.include?("install"), "expected install in the command list: #{output}")
end

output, code = run_karafka("server")
assert(code != 0, "expected `karafka server` to fail: #{output}")
assert(output.include?("Boot File Missing"), "expected a boot file error: #{output}")

output, code = run_karafka("unknown")
assert(code != 0, "expected `karafka unknown` to fail: #{output}")
