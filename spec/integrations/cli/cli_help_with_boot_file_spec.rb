# frozen_string_literal: true

# Karafka must print the list of commands for `help`, `--help`, `-h` and the bare command also
# when a boot file is present, because the command list does not depend on the app config.

require "open3"
require "tmpdir"

# Path to a boot file with a valid but empty Karafka app configuration
BOOT_FILE = File.join(Dir.mktmpdir, "karafka.rb")

File.write(
  BOOT_FILE,
  <<~BOOT
    # frozen_string_literal: true

    class KarafkaApp < Karafka::App
      setup do |config|
        config.kafka = { 'bootstrap.servers': '127.0.0.1:9092' }
        config.client_id = 'test_app'
      end

      routes.draw do
        # Intentionally empty
      end
    end
  BOOT
)

# Runs bin/karafka with a boot file that exists
# @param args [Array<String>] arguments to pass to the CLI
# @return [Array<String, Integer>] combined stdout and stderr and the process exit code
def run_karafka(*args)
  stdout, stderr, status = Open3.capture3(
    { "KARAFKA_BOOT_FILE" => BOOT_FILE },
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

# Commands with their own options keep handling `--help` on their own
output, code = run_karafka("server", "--help")
assert_equal(0, code, "expected `karafka server --help` to exit 0: #{output}")
assert(output.include?("Usage:"), "expected the server command usage: #{output}")

["unknown", "--version", ""].each do |command|
  output, code = run_karafka(command)

  assert(code != 0, "expected `karafka #{command}` to fail: #{output}")
  assert(
    output.include?("Unrecognized command"),
    "expected an unrecognized command error: #{output}"
  )
end
