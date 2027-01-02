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
  it { assert_equal [], described_class::FEATURES }

  # Without `transaction` in user code, a transactional producer wraps each marking in its own one
  describe "marking with a transactional producer" do
    let(:consumer) do
      strategy = described_class

      Class.new(Karafka::BaseConsumer).new.tap do |instance|
        instance.singleton_class.include(strategy)
        instance.coordinator = coordinator
        instance.client = client
        instance.producer = producer
      end
    end

    let(:coordinator) { build(:processing_coordinator_pro, seek_offset: 5) }
    let(:topic_name) { coordinator.topic.name }
    let(:partition) { coordinator.partition }
    let(:marked_message) { Karafka::Messages::Seek.new(topic_name, partition, 7) }
    let(:client) do
      stub(assignment_lost?: false, cooperatively_assigned?: true)
        .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
    end
    let(:producer) { stub(transactional?: true).responds_like_instance_of(WaterDrop::Producer) }
    let(:commit_config) { Karafka::App.config.internal.connection.proxy.commit }
    let(:original_max_attempts) { commit_config.max_attempts }
    let(:original_wait_time) { commit_config.wait_time }
    let(:original_max_wait_time) { commit_config.generation.max_wait_time }
    let(:marking_calls) { [] }
    let(:sleep_calls) { [] }
    let(:commit_calls) { [] }
    let(:illegal_generation) { Rdkafka::RdkafkaError.new(22) }
    let(:unknown_member_id) { Rdkafka::RdkafkaError.new(25) }
    let(:rebalance_in_progress) { Rdkafka::RdkafkaError.new(27) }
    let(:fenced) { Rdkafka::RdkafkaError.new(-144) }

    before do
      original_max_attempts
      original_wait_time
      original_max_wait_time

      calls = commit_calls
      producer.define_singleton_method(:transaction) do |&block|
        block.call
        calls << true
      end

      consumer.stubs(:sleep).with { |time| sleep_calls << time }
    end

    after do
      commit_config.max_attempts = original_max_attempts
      commit_config.wait_time = original_wait_time
      commit_config.generation.max_wait_time = original_max_wait_time
    end

    # @param results [Array<Rdkafka::RdkafkaError, nil>] error to raise or nil for a success, one
    #   per attempt. The last one repeats
    def mark_results(*results)
      calls = marking_calls

      producer.define_singleton_method(:transaction_mark_as_consumed) do |*args|
        calls << args
        error = results[calls.size - 1] || (results.last if calls.size > results.size)
        raise error if error
      end
    end

    %i[mark_as_consumed mark_as_consumed!].each do |marking_method|
      describe "##{marking_method}" do
        it "expect to mark once when nothing fails" do
          mark_results(nil)
          client.expects(:cooperatively_assigned?).never

          assert_same true, consumer.public_send(marking_method, marked_message, "meta")
          assert_equal [[client, marked_message, "meta"]], marking_calls
          assert_equal 1, commit_calls.size
          assert_equal 8, consumer.seek_offset
        end

        it "expect to repeat the transaction with the metadata while we keep the partition" do
          mark_results(illegal_generation, illegal_generation, nil)

          assert_same true, consumer.public_send(marking_method, marked_message, "meta")
          assert_equal [[client, marked_message, "meta"]] * 3, marking_calls
          assert_equal [0.1, 0.1], sleep_calls
          assert_equal 1, commit_calls.size
          assert_equal 8, consumer.seek_offset
        end

        it "expect to check the ownership of the marked partition" do
          mark_results(illegal_generation, nil)
          client
            .expects(:cooperatively_assigned?)
            .with(topic_name, partition)
            .twice
            .returns(true)

          assert_same true, consumer.public_send(marking_method, marked_message)
        end

        it "expect to keep retrying on a rebalance that follows the old generation" do
          mark_results(illegal_generation, rebalance_in_progress, nil)

          assert_same true, consumer.public_send(marking_method, marked_message)
          assert_equal 3, marking_calls.size
        end

        it "expect to raise without a retry on a rebalance alone" do
          mark_results(rebalance_in_progress)

          error = assert_raises(Rdkafka::RdkafkaError) do
            consumer.public_send(marking_method, marked_message)
          end

          assert_equal :rebalance_in_progress, error.code
          assert_equal 1, marking_calls.size
          assert_equal 5, consumer.seek_offset
        end

        it "expect to return false without a retry when the partition is lost" do
          mark_results(illegal_generation)
          client.stubs(:cooperatively_assigned?).returns(false)

          assert_same false, consumer.public_send(marking_method, marked_message)
          assert_equal 1, marking_calls.size
          assert_empty sleep_calls
          assert_equal 5, consumer.seek_offset
        end

        it "expect to return false and not to commit when the partition is lost during a retry" do
          mark_results(illegal_generation, nil)
          client.stubs(:cooperatively_assigned?).returns(true, false)

          assert_same false, consumer.public_send(marking_method, marked_message)
          assert_equal 2, marking_calls.size
          assert_empty commit_calls
          assert_equal 5, consumer.seek_offset
        end

        it "expect to return false without a retry when we are no longer a member" do
          mark_results(unknown_member_id)

          assert_same false, consumer.public_send(marking_method, marked_message)
          assert_equal 1, marking_calls.size
          assert_equal 5, consumer.seek_offset
        end

        it "expect to raise without a retry on an error that a retry cannot fix" do
          mark_results(fenced)

          error = assert_raises(Rdkafka::RdkafkaError) do
            consumer.public_send(marking_method, marked_message)
          end

          assert_equal :fenced, error.code
          assert_equal 1, marking_calls.size
          assert_equal 5, consumer.seek_offset
        end

        it "expect to raise when a retry fails with an error that a retry cannot fix" do
          mark_results(illegal_generation, fenced)

          error = assert_raises(Rdkafka::RdkafkaError) do
            consumer.public_send(marking_method, marked_message)
          end

          assert_equal :fenced, error.code
          assert_equal 2, marking_calls.size
        end

        it "expect to return false on any error when the assignment is lost" do
          mark_results(fenced)
          client.stubs(:assignment_lost?).returns(false, false, true)

          assert_same false, consumer.public_send(marking_method, marked_message)
          assert_equal 1, marking_calls.size
          assert_equal 5, consumer.seek_offset
        end

        it "expect to return false when the assignment is lost before the commit" do
          mark_results(nil)
          client.stubs(:assignment_lost?).returns(false, false, true)

          assert_same false, consumer.public_send(marking_method, marked_message)
          assert_empty commit_calls
          assert_equal 5, consumer.seek_offset
        end

        it "expect to raise once the time for the retries is used up" do
          commit_config.max_attempts = 3
          commit_config.wait_time = 20
          commit_config.generation.max_wait_time = 20
          consumer.stubs(:sleep).with { |time| Kernel.sleep(time) }
          mark_results(illegal_generation)
          started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)

          error = assert_raises(Rdkafka::RdkafkaError) do
            consumer.public_send(marking_method, marked_message)
          end

          time_taken = Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond) - started_at

          assert_equal :illegal_generation, error.code
          # A wait never ends early, so at most 3 of them fit within 60 ms
          assert_includes 2..4, marking_calls.size
          assert_operator time_taken, :>=, 60
          assert_equal 5, consumer.seek_offset
        end

        it "expect to raise without a retry inside of a user transaction" do
          mark_results(illegal_generation)

          error = assert_raises(Rdkafka::RdkafkaError) do
            consumer.transaction { consumer.public_send(marking_method, marked_message) }
          end

          assert_equal :illegal_generation, error.code
          assert_equal 1, marking_calls.size
          assert_equal 5, consumer.seek_offset
        end
      end
    end
  end
end
