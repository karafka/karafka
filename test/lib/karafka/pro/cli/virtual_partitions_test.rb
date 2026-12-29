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
  let(:new_calls) { [] }
  let(:call_calls) { [] }

  let(:command) { described_class.new }

  let(:report_cmd) { Karafka::Pro::Cli::VirtualPartitions::Report }
  let(:report_instance) { stub.responds_like_instance_of(report_cmd) }

  let(:stubbed_report) { true }

  before do
    next unless stubbed_report

    # Built before the stub, as it uses the stubbed class
    report_instance
    report_instance.stubs(:call).with { |*args| call_calls << args }
    report_cmd.stubs(:new).with { |*args| new_calls << args }.returns(report_instance)
  end

  it do
    assert_includes described_class.names, "virtual_partitions"
    assert_includes described_class.names, "vps"
  end

  describe "#call" do
    context 'when action is "report"' do
      before { override_const("ARGV", %w[vps report]) }

      it "displays the default report" do
        command.call("report")

        assert_equal [[nil]], new_calls
        assert_equal 1, call_calls.size
      end

      it 'assumes "report" as default action when none provided' do
        command.call

        assert_equal [[nil]], new_calls
      end
    end

    context "when a path is given after the action" do
      before { override_const("ARGV", %w[vps report path/to/file.json]) }

      it "displays the given report" do
        command.call("report")

        assert_equal [["path/to/file.json"]], new_calls
      end
    end

    context "when the report cannot be displayed" do
      before do
        override_const("ARGV", %w[vps report])
        report_instance
          .stubs(:call)
          .raises(Karafka::Errors::CommandValidationError, "Estimate report is not valid: x")
      end

      it "prints the error and exits with an error" do
        error = nil
        output, = capture_io { error = assert_raises(SystemExit) { command.call("report") } }

        assert_equal 1, error.status
        assert_equal "Estimate report is not valid: x\n", output
      end
    end

    context "when the report file is missing" do
      let(:stubbed_report) { false }

      before { override_const("ARGV", %w[vps report /nonexistent/report.json]) }

      it "raises the system error" do
        assert_raises(Errno::ENOENT) { command.call("report") }
      end
    end

    context 'when action is "help"' do
      it "prints the available actions" do
        output, = capture_io { command.call("help") }

        assert_match(/^ +report \[path\] +#.*\n +help +#/, output)
      end
    end

    context "when action is invalid" do
      it "raises UnrecognizedCommandError with appropriate message" do
        error = assert_raises(Karafka::Errors::UnrecognizedCommandError) { command.call("invalid_action") }

        assert_equal "invalid_action", error.message
      end
    end
  end
end
