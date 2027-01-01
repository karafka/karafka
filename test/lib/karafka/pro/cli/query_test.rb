# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

describe_current do
  let(:command) { described_class.new }

  let(:registry) { Karafka::Pro::Actions::Registry.new }
  let(:stdout_file) { Tempfile.create("query").tap { |file| file.sync = true } }
  let(:result) { JSON.parse(File.read(stdout_file.path)) }
  let(:action) do
    Class.new(Karafka::Pro::Actions::Read) do
      action_name "spec"
      description "Spec action"
      arg :topic_name, type: :string, description: "Topic", required: true
      arg :count, type: :integer, description: "Count"

      def call(topic_name:, count: 1)
        { topic: topic_name, count: count }
      end
    end
  end

  before do
    Karafka::Pro::Actions.post_setup(Karafka::App.config)
    registry.add(action)
    Karafka::Pro::Actions.stubs(:registry).returns(registry)
    $stdout = stdout_file
  end

  after { $stdout = STDOUT }

  def run_command(*argv)
    override_const("ARGV", ["query", *argv])
    command.call(argv.first&.start_with?("-") ? nil : argv.first)
  end

  # Captures also what is written straight to the file descriptor, for example by the logger
  def capture_stderr
    original = $stderr.dup

    Tempfile.create("query_stderr") do |file|
      $stderr.reopen(file)
      yield
      $stderr.flush
      File.read(file.path)
    ensure
      $stderr.reopen(original)
      original.close
    end
  end

  def exit_status(*argv)
    run_command(*argv)
  rescue SystemExit => e
    e.status
  end

  it { assert_equal ["query"], described_class.names }

  context "when no action is given" do
    before { run_command("--help", "--json") }

    it { assert_same true, result["ok"] }
    it { assert_equal ["spec"], result["data"]["actions"].map { |a| a["name"] } }
    it { assert_equal ["topic_name"], result["data"]["actions"].first["args"]["required"] }
  end

  context "when help is the action" do
    before { run_command("help") }

    it { assert_equal 1, result["data"]["actions"].size }
  end

  context "when running an action with flags" do
    before { run_command("spec", "--topic-name", "orders", "--count", "3", "--json") }

    it { assert_same true, result["ok"] }
    it { assert_equal({ "topic" => "orders", "count" => 3 }, result["data"]) }
  end

  context "when asking for help of an action" do
    before { run_command("spec", "--help") }

    it { assert_equal "spec", result["data"]["name"] }
  end

  context "when a flag is unknown" do
    it { assert_equal 2, exit_status("spec", "--other", "x") }

    it "expect to print invalid_args" do
      exit_status("spec", "--other", "x")

      assert_equal({ "ok" => false, "error" => "invalid_args" }, result.slice("ok", "error"))
    end
  end

  context "when an integer flag has a wrong value" do
    it { assert_equal 2, exit_status("spec", "--topic_name", "x", "--count", "x") }
  end

  context "when a positional argument is given" do
    it { assert_equal 2, exit_status("spec", "orders") }
  end

  context "when a required flag is missing" do
    it { assert_equal 2, exit_status("spec") }
  end

  context "when the command line cannot be parsed" do
    def details(*argv)
      exit_status(*argv)

      result["details"]
    end

    it "expect to key an unknown flag by its argument name" do
      assert_equal({ "errors" => { "other_flag" => "is not an argument of this action" } }, details("spec", "--other-flag", "x"))
    end

    it "expect to key a wrong value by the declared argument name" do
      assert_equal({ "errors" => { "count" => "has a wrong type or format" } }, details("spec", "--topic_name", "x", "--count", "x"))
    end

    it "expect a dashed flag to use the declared argument name" do
      assert_equal details("spec", "--topic-name", "x", "--count", "x").fetch("errors").keys, details("spec", "--topic_name", "x", "--count", "x").fetch("errors").keys
    end

    it "expect a flag with an inline value to use the declared argument name" do
      assert_equal({ "errors" => { "count" => "has a wrong type or format" } }, details("spec", "--topic_name", "x", "--count=x"))
    end

    it "expect a single dash flag to use its name" do
      assert_equal({ "errors" => { "x" => "is not an argument of this action" } }, details("spec", "-x"))
    end

    it "expect a flag without a value to be reported as required" do
      assert_equal({ "errors" => { "topic_name" => "must be present" } }, details("spec", "--topic_name"))
    end

    it "expect a positional argument to be reported as unknown" do
      assert_equal({ "errors" => { "orders" => "is not an argument of this action" } }, details("spec", "orders"))
    end
  end

  context "when the command line is not valid UTF-8" do
    {
      ["spec", "--topic_name", "\xFF"] => { "topic_name" => "has a wrong type or format" },
      ["spec", "--topic_name=\xFF"] => { "topic_name" => "has a wrong type or format" },
      ["spec", "--topic_name", "x", "--count", "\xFF"] => { "count" => "has a wrong type or format" },
      ["spec", "--\xFF"] => { "\uFFFD" => "is not an argument of this action" },
      ["spec", "\xFF"] => { "\uFFFD" => "is not an argument of this action" },
      ["--\xFF"] => { "\uFFFD" => "needs an action before it" }
    }.each do |argv, errors|
      it "expect #{argv.inspect} to print invalid_args" do
        assert_equal 2, exit_status(*argv)
        assert_equal({ "error" => "invalid_args", "details" => { "errors" => errors } }, result.slice("error", "details"))
      end
    end

    it "expect an unknown action to print unknown_action" do
      assert_equal 2, exit_status("\xFFx")
      assert_equal "\uFFFDx", result["details"]["action"]
    end

    it "expect to pass valid non-ASCII values" do
      run_command("spec", "--topic_name", "ż")

      assert_equal "ż", result["data"]["topic"]
    end
  end

  context "when flags come before the action" do
    it { assert_equal 2, exit_status("--json", "spec") }

    it "expect to print invalid_args instead of the catalog" do
      exit_status("--json", "spec")

      assert_equal({ "error" => "invalid_args", "details" => { "errors" => { "spec" => "needs an action before it" } } }, result.slice("error", "details"))
    end

    it "expect to key a flag before the action by its argument name" do
      exit_status("--per-page=5", "spec")

      assert_equal({ "errors" => { "per_page" => "needs an action before it" } }, result["details"])
    end
  end

  context "when the action writes to stdout" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"

        def call
          $stdout.puts("log line")
          Karafka.logger.info("log line")
          { done: true }
        end
      end
    end

    it "expect stdout to hold only the envelope" do
      stderr = capture_stderr { run_command("spec") }

      assert_match(/log line/, stderr)

      assert_equal 1, File.read(stdout_file.path).lines.size
      assert_equal({ "done" => true }, result["data"])
    end
  end

  context "when the action is unknown" do
    it { assert_equal 2, exit_status("delete") }

    it "expect to print unknown_action" do
      exit_status("delete")

      assert_equal "unknown_action", result["error"]
    end
  end

  context "when the resource is not found" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"

        def call
          raise Karafka::Pro::Actions::Errors::NotFoundError, "x"
        end
      end
    end

    it { assert_equal 3, exit_status("spec") }
  end

  context "when the action fails" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"

        def call
          raise StandardError
        end
      end
    end

    it { assert_equal 1, exit_status("spec") }
  end
end
