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
  let(:mark_as_consumed_calls) { [] }
  let(:seek_calls) { [] }
  let(:update_state_calls) { [] }
  let(:apply_command_calls) { [] }
  let(:call_calls) { [] }
  let(:replay_calls) { [] }
  let(:eofed_calls) { [] }

  let(:consumer) { described_class.new }

  let(:executor) { Karafka::Pro::RecurringTasks::Executor.new }
  let(:messages) { [stub(payload: payload, offset: 1).responds_like_instance_of(Karafka::Messages::Message)] }
  let(:payload) { { type: "schedule", schedule_version: "1.0.0" } }
  let(:topic) { stub(name: "topic_name").responds_like_instance_of(Karafka::Routing::Topic) }
  let(:partition) { 0 }
  let(:expected_error) { Karafka::Pro::RecurringTasks::Errors::IncompatibleScheduleError }

  before do
    # Built before the stub, as it uses the stubbed method
    executor
    Karafka::Pro::RecurringTasks::Executor.stubs(:new).returns(executor)

    consumer.stubs(:messages).returns(messages)
    consumer.stubs(:topic).returns(topic)
    consumer.stubs(:partition).returns(partition)
    consumer.stubs(:mark_as_consumed).with { |*args| mark_as_consumed_calls << args }.returns(nil)
    consumer.stubs(:seek).with { |*args| seek_calls << args }.returns(nil)
    consumer.stubs(:eofed?).returns(false)

    executor.stubs(:incompatible?).returns(false)
    executor.stubs(:replaying?).returns(false)
    executor.stubs(:update_state).with { |*args| update_state_calls << args }.returns(nil)
    executor.stubs(:apply_command).with { |*args| apply_command_calls << args }.returns(nil)
    executor.stubs(:call).with { |*args| call_calls << args }.returns(nil)
    executor.stubs(:replay).with { |*args| replay_calls << args }.returns(nil)
  end

  describe "#initialize" do
    it "initializes an executor" do
      assert_equal executor, consumer.instance_variable_get(:@executor)
    end
  end

  describe "#consume" do
    context "when the schedule is incompatible" do
      before { executor.stubs(:incompatible?).returns(true) }

      it "raises an IncompatibleScheduleError" do
        assert_raises(expected_error) { consumer.consume }
      end
    end

    context 'when the message type is "schedule"' do
      context "when executor is replaying" do
        before { executor.stubs(:replaying?).returns(true) }

        it "updates the executor state" do
          consumer.consume
          assert_equal [[payload]], update_state_calls
        end

        context "when the message offset is zero" do
          before { messages.first.stubs(:offset).returns(0) }

          it "does not mark as consumed" do
            consumer.consume
            assert_equal [], mark_as_consumed_calls
          end
        end

        context "when the message offset is greater than zero" do
          it "marks the previous offset as consumed" do
            consumer.consume

            assert_equal(
              [[Karafka::Messages::Seek]],
              mark_as_consumed_calls.map { |args| args.map(&:class) }
            )
          end
        end
      end
    end

    context 'when the message type is "command"' do
      let(:payload) { { type: "command", command: { name: "disable" }, task: { id: "task1" } } }

      it "applies the command using the executor" do
        consumer.consume
        assert_equal [[payload]], apply_command_calls
      end

      context "when executor is not replaying" do
        it "executes the executor" do
          consumer.consume
          assert_equal 1, call_calls.size
        end
      end
    end

    context "when the message type is unsupported" do
      let(:payload) { { type: "unsupported_type" } }

      it "raises an UnsupportedCaseError" do
        assert_raises(Karafka::Errors::UnsupportedCaseError) { consumer.consume }
      end
    end

    context "when eof is reached" do
      before { consumer.stubs(:eofed?).returns(true) }

      it "calls eofed method" do
        consumer.stubs(:eofed).with { |*args| eofed_calls << args }
        consumer.consume
        assert_equal 1, eofed_calls.size
      end
    end
  end

  describe "#eofed" do
    context "when executor is replaying" do
      before { executor.stubs(:replaying?).returns(true) }

      it "replays the executor" do
        consumer.eofed
        assert_equal 1, replay_calls.size
      end
    end

    context "when executor is not replaying" do
      it "does nothing" do
        consumer.eofed
        assert_equal [], replay_calls
      end
    end
  end

  describe "#tick" do
    context "when executor is replaying" do
      before { executor.stubs(:replaying?).returns(true) }

      it "does not execute the executor" do
        consumer.tick
        assert_equal [], call_calls
      end
    end

    context "when the schedule is incompatible" do
      before { executor.stubs(:incompatible?).returns(true) }

      context "when there are no messages" do
        before { consumer.stubs(:messages).returns([]) }

        it "raises an IncompatibleScheduleError" do
          assert_raises(expected_error) { consumer.tick }
        end
      end

      context "when there are messages" do
        it "seeks to the previous offset" do
          consumer.tick
          assert_equal [[messages.last.offset - 1]], seek_calls
        end
      end
    end

    context "when executor is not replaying and the schedule is compatible" do
      it "executes the executor" do
        consumer.tick
        assert_equal 1, call_calls.size
      end
    end
  end
end
