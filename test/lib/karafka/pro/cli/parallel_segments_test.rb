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
  let(:distribute_cmd_new_calls) { [] }
  let(:collapse_cmd_new_calls) { [] }
  let(:distribute_instance_call_calls) { [] }
  let(:collapse_instance_call_calls) { [] }

  let(:command) { described_class.new }

  let(:distribute_cmd) { Karafka::Pro::Cli::ParallelSegments::Distribute }
  let(:distribute_instance) { stub.responds_like_instance_of(distribute_cmd) }
  let(:collapse_cmd) { Karafka::Pro::Cli::ParallelSegments::Collapse }
  let(:collapse_instance) { stub.responds_like_instance_of(collapse_cmd) }
  let(:options) { { groups: ["test-group"], force: false } }

  before do
    command.stubs(:options).returns(options)
    distribute_cmd.stubs(:new).with { |*args| distribute_cmd_new_calls << args }.returns(distribute_instance)
    collapse_cmd.stubs(:new).with { |*args| collapse_cmd_new_calls << args }.returns(collapse_instance)
    distribute_instance.stubs(:call).with { |*args| distribute_instance_call_calls << args }
    collapse_instance.stubs(:call).with { |*args| collapse_instance_call_calls << args }
  end

  describe "#call" do
    context 'when action is "distribute"' do
      it "initializes Distribute with options and calls it" do
        command.call("distribute")

        assert_equal [[options]], distribute_cmd_new_calls
        assert_equal 1, distribute_instance_call_calls.size
      end

      it 'assumes "distribute" as default action when none provided' do
        command.call

        assert_equal [[options]], distribute_cmd_new_calls
        assert_equal 1, distribute_instance_call_calls.size
      end
    end

    context 'when action is "collapse"' do
      it "initializes Collapse with options and calls it" do
        command.call("collapse")

        assert_equal [[options]], collapse_cmd_new_calls
        assert_equal 1, collapse_instance_call_calls.size
      end
    end

    context 'when action is "reset"' do
      it "calls both collapse and distribute in sequence" do
        command.call("reset")

        assert_equal [[options]], collapse_cmd_new_calls
        assert_equal 1, collapse_instance_call_calls.size
        assert_equal [[options]], distribute_cmd_new_calls
        assert_equal 1, distribute_instance_call_calls.size
      end
    end

    context 'when action is "help"' do
      it "prints the available actions without running any operation" do
        output, = capture_io { command.call("help") }

        assert_match(/^ +distribute +#.*\n +collapse +#.*\n +reset +#.*\n +help +#/, output)
        assert_empty distribute_cmd_new_calls
        assert_empty collapse_cmd_new_calls
      end
    end

    context "when action is invalid" do
      it "raises UnrecognizedCommandError with the action as the message" do
        error = assert_raises(Karafka::Errors::UnrecognizedCommandError) { command.call("invalid_action") }

        assert_equal "invalid_action", error.message
      end
    end
  end
end
