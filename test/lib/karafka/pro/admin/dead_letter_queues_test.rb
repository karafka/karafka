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
  let(:producer_produce_many_sync_calls) { [] }
  let(:karafka_producer_produce_many_sync_calls) { [] }

  let(:dlq_topic_name) { generate_topic_name }
  let(:target_topic_name) { generate_topic_name }
  let(:source_topic_name) { generate_topic_name }

  let(:target_messages) { Karafka::Admin.read_topic(target_topic_name, 0, 100, 0) }

  describe "#copy" do
    before do
      # Other specs can leave a custom producer as the app one
      Karafka.stubs(:producer).returns(PRODUCERS.regular)
      Karafka::Admin.create_topic(dlq_topic_name, 2, 1)
      Karafka::Admin.create_topic(target_topic_name, 1, 1)
    end

    # Writes `plain_before` plain messages to partition 0, opens a transaction that writes
    # `in_transaction` messages and stays open, then writes `plain_after` plain messages. The
    # transaction's first offset holds partition 0's last stable offset back until
    # `#close_open_transaction`, so a copy starting past it cannot reach the end of the partition
    # while the transaction is open.
    def open_transaction(plain_before:, in_transaction:, plain_after:)
      PRODUCERS.regular.produce_many_sync(
        Array.new(plain_before) { |i| { topic: dlq_topic_name, partition: 0, payload: "0-#{i}" } }
      )

      open_transaction_thread do
        in_transaction.times do |i|
          PRODUCERS.transactional.produce_sync(
            topic: dlq_topic_name, partition: 0, payload: "0-#{plain_before + i}"
          )
        end
      end

      PRODUCERS.regular.produce_many_sync(
        Array.new(plain_after) do |i|
          { topic: dlq_topic_name, partition: 0, payload: "0-#{plain_before + in_transaction + i}" }
        end
      )
    end

    # Opens a transaction on partition 0 and leaves it open until `#close_open_transaction`. The
    # block runs inside the transaction and produces its messages. Assigns `@transaction` and
    # `@transaction_release` for `#close_open_transaction`.
    def open_transaction_thread
      release = Queue.new
      opened = Queue.new
      # Assign before the thread starts, so a raise inside it still lets `#close_open_transaction`
      # release and join it instead of failing on a nil queue and leaving the transaction open.
      @transaction_release = release

      @transaction = Thread.new do
        PRODUCERS.transactional.transaction do
          yield
          opened << true
          release.pop
        end
      end

      # End the wait on a timeout or on thread death, so a transaction that never opens fails the
      # test instead of hanging the suite.
      raise "the transaction did not open" unless wait_for_opened(opened, @transaction)
    end

    # Waits up to 30 seconds for the transaction to open, giving up early when the thread dies.
    # @return [Boolean] true when the transaction opened
    def wait_for_opened(opened, thread)
      60.times do
        return true if opened.pop(timeout: 0.5)
        return false unless thread.alive?
      end

      false
    end

    def close_open_transaction
      @transaction_release << true
      raise "the transaction did not end" unless @transaction.join(30)
    end

    # Runs a copy in a thread bounded by a join, so a regression that makes it wait for the open
    # transaction fails the assertion instead of hanging the suite. Returns the copied count, or
    # nil when the copy did not return in time.
    def bounded_copy(**options)
      thread = Thread.new do
        described_class.copy(dlq_topic_name, producer: PRODUCERS.regular, **options)
      end

      thread.join(15) ? thread.value : nil
    end

    context "when the arguments are invalid" do
      it "raises without dispatching" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { described_class.copy(dlq_topic_name, partitions: []) }
      end
    end

    context "when copying to a target topic" do
      before do
        PRODUCERS.regular.produce_many_sync(
          [
            { topic: dlq_topic_name, partition: 0, payload: "0", key: "k0" },
            { topic: dlq_topic_name, partition: 1, payload: "1", headers: { "a" => "b" } }
          ]
        )
      end

      it "copies messages of all the partitions with their key and headers" do
        assert_equal 2, described_class.copy(dlq_topic_name, target_topic_name: target_topic_name)

        assert_equal %w[0 1], target_messages.map(&:raw_payload).sort
        assert_equal "k0", target_messages.find { |m| m.raw_payload == "0" }.raw_key
        assert_equal(
          [{ "replay_count" => "1" }, { "a" => "b", "replay_count" => "1" }],
          target_messages.map(&:raw_headers).sort_by(&:size)
        )
      end
    end

    context "when copying an offset range of given partitions" do
      before do
        PRODUCERS.regular.produce_many_sync(
          Array.new(10) { |i| { topic: dlq_topic_name, partition: 1, payload: i.to_s } } +
            [{ topic: dlq_topic_name, partition: 0, payload: "other" }]
        )
      end

      it "copies only the messages of the range" do
        assert_equal 3, described_class.copy(
          dlq_topic_name,
          target_topic_name: target_topic_name,
          partitions: [1],
          start_offset: 3,
          end_offset: 6
        )

        assert_equal %w[3 4 5], target_messages.map(&:raw_payload)
      end
    end

    context "when the start offset is a time" do
      let(:now_ms) { (Time.now.to_f * 1_000).to_i }

      before do
        PRODUCERS.regular.produce_many_sync(
          [
            { topic: dlq_topic_name, partition: 0, payload: "old", timestamp: now_ms - 600_000 },
            { topic: dlq_topic_name, partition: 0, payload: "new", timestamp: now_ms }
          ]
        )
      end

      it "copies the messages from that time" do
        assert_equal 1, described_class.copy(
          dlq_topic_name,
          target_topic_name: target_topic_name,
          start_offset: Time.at((now_ms - 60_000) / 1_000.0)
        )

        assert_equal %w[new], target_messages.map(&:raw_payload)
      end
    end

    context "when the end offset is above the high watermark" do
      before do
        PRODUCERS.regular.produce_many_sync(
          Array.new(3) { |i| { topic: dlq_topic_name, partition: 0, payload: i.to_s } }
        )
      end

      it "copies until the high watermark" do
        assert_equal 3, described_class.copy(
          dlq_topic_name,
          target_topic_name: target_topic_name,
          partitions: [0],
          end_offset: 100
        )
      end
    end

    context "when copying more messages than one batch" do
      before do
        PRODUCERS.regular.produce_many_sync(
          Array.new(2_500) { |i| { topic: dlq_topic_name, partition: 0, payload: i.to_s } }
        )
      end

      let(:target_messages) { Karafka::Admin.read_topic(target_topic_name, 0, 3_000, 0) }

      it "copies all of them in order" do
        assert_equal 2_500, described_class.copy(dlq_topic_name, target_topic_name: target_topic_name)

        assert_equal Array.new(2_500, &:to_s), target_messages.map(&:raw_payload)
      end
    end

    context "when the low watermark is above the batch size" do
      before do
        PRODUCERS.regular.produce_many_sync(
          Array.new(1_300) { |i| { topic: dlq_topic_name, partition: 0, payload: i.to_s } }
        )

        Karafka::Admin.delete_records({ dlq_topic_name => [{ partition: 0, offset: 1_200 }] })
      end

      it "copies from the low watermark" do
        assert_equal 100, described_class.copy(dlq_topic_name, target_topic_name: target_topic_name)

        assert_equal "1200", target_messages.map(&:raw_payload).first
      end
    end

    context "when an offset gap is larger than the batch size" do
      before do
        PRODUCERS.regular.produce_sync(topic: dlq_topic_name, partition: 0, payload: "first")

        PRODUCERS.transactional.transaction do
          PRODUCERS.transactional.produce_many_sync(
            Array.new(1_100) { { topic: dlq_topic_name, partition: 0, payload: "aborted" } }
          )

          raise WaterDrop::AbortTransaction
        end

        PRODUCERS.regular.produce_sync(topic: dlq_topic_name, partition: 0, payload: "last")

        # The abort marker can land after the transaction call returns. Until it does, a
        # read_committed read stops at the LSO and never reaches `last`, so the copy below would
        # copy only `first`. Wait until a read of the whole partition returns `last`.
        high = Karafka::Admin.read_watermark_offsets(dlq_topic_name, 0).last
        50.times do
          payloads = Karafka::Admin.read_topic(dlq_topic_name, 0, high, 0).map(&:raw_payload)
          break if payloads.include?("last")

          sleep(0.1)
        end
      end

      it "copies the messages after the gap" do
        assert_equal 2, described_class.copy(dlq_topic_name, target_topic_name: target_topic_name)

        assert_equal %w[first last], target_messages.map(&:raw_payload)
      end
    end

    context "when the end offset is on a transaction marker and later messages exist" do
      before do
        2.times do |round|
          PRODUCERS.transactional.transaction do
            PRODUCERS.transactional.produce_many_sync(
              Array.new(3) { |i| { topic: dlq_topic_name, partition: 0, payload: "#{round}-#{i}" } }
            )
          end
        end
      end

      it "stops at the end offset" do
        assert_equal 3, described_class.copy(
          dlq_topic_name,
          target_topic_name: target_topic_name,
          partitions: [0],
          end_offset: 4
        )

        assert_equal %w[0-0 0-1 0-2], target_messages.map(&:raw_payload)
      end
    end

    context "when the start offset is past the last stable offset" do
      before do
        open_transaction(plain_before: 10, in_transaction: 5, plain_after: 5)

        PRODUCERS.regular.produce_many_sync(
          Array.new(20) { |i| { topic: dlq_topic_name, partition: 1, payload: "1-#{i}" } }
        )
      end

      after { close_open_transaction }

      it "copies 0 from that partition and the other partition in full" do
        assert_equal 8, bounded_copy(
          target_topic_name: target_topic_name,
          partitions: [1, 0],
          start_offset: 12,
          end_offset: 20
        )
      end
    end

    context "when the start time is inside an open transaction" do
      let(:now_ms) { (Time.now.to_f * 1_000).to_i }

      before do
        PRODUCERS.regular.produce_many_sync(
          [
            { topic: dlq_topic_name, partition: 0, payload: "0-0", timestamp: now_ms - 600_000 },
            { topic: dlq_topic_name, partition: 0, payload: "0-1", timestamp: now_ms - 300_000 }
          ]
        )

        open_transaction_thread do
          3.times do |i|
            PRODUCERS.transactional.produce_sync(
              topic: dlq_topic_name,
              partition: 0,
              payload: "0-#{2 + i}",
              timestamp: now_ms - 200_000 + i * 100_000
            )
          end
        end
      end

      after { close_open_transaction }

      it "copies 0 from that partition" do
        # The time matches the second message of the transaction, so the resolved start offset is
        # past the last stable offset the open transaction holds partition 0 at.
        assert_equal 0, bounded_copy(
          target_topic_name: target_topic_name,
          partitions: [0],
          start_offset: Time.at((now_ms - 100_000) / 1_000.0)
        )
      end
    end

    context "when the range goes past an open transaction" do
      before { open_transaction(plain_before: 10, in_transaction: 5, plain_after: 5) }

      after { close_open_transaction }

      it "copies only the messages before the transaction" do
        assert_equal 10, bounded_copy(
          target_topic_name: target_topic_name,
          partitions: [0],
          start_offset: 0,
          end_offset: 20
        )
      end
    end

    context "when a transaction marker is right before the last stable offset" do
      before do
        PRODUCERS.transactional.transaction do
          PRODUCERS.transactional.produce_many_sync(
            Array.new(3) { |i| { topic: dlq_topic_name, partition: 0, payload: "0-#{i}" } }
          )
        end

        open_transaction_thread do
          2.times do |i|
            PRODUCERS.transactional.produce_sync(
              topic: dlq_topic_name, partition: 0, payload: "open-#{i}"
            )
          end
        end
      end

      after { close_open_transaction }

      it "copies the committed messages and returns at once" do
        # The commit marker lands at offset 3, so the last stable offset is 4 and the open
        # transaction holds it there. The range ends at 4, just past the marker, so the copy reads
        # the three committed messages and stops without waiting for the open transaction.
        assert_equal 3, bounded_copy(target_topic_name: target_topic_name, partitions: [0])

        assert_equal %w[0-0 0-1 0-2], target_messages.map(&:raw_payload)
      end
    end

    context "when the transaction around the start offset was aborted" do
      before do
        PRODUCERS.regular.produce_many_sync(
          Array.new(3) { |i| { topic: dlq_topic_name, partition: 0, payload: "0-#{i}" } }
        )

        PRODUCERS.transactional.transaction do
          PRODUCERS.transactional.produce_many_sync(
            Array.new(3) { |i| { topic: dlq_topic_name, partition: 0, payload: "aborted-#{i}" } }
          )

          raise WaterDrop::AbortTransaction
        end

        PRODUCERS.regular.produce_many_sync(
          Array.new(3) { |i| { topic: dlq_topic_name, partition: 0, payload: "0-#{6 + i}" } }
        )

        # The abort marker can land after the transaction call returns, so wait until a read of the
        # whole partition returns the message written after the aborted transaction.
        high = Karafka::Admin.read_watermark_offsets(dlq_topic_name, 0).last
        50.times do
          payloads = Karafka::Admin.read_topic(dlq_topic_name, 0, high, 0).map(&:raw_payload)
          break if payloads.include?("0-6")

          sleep(0.1)
        end
      end

      it "copies the plain messages after the aborted transaction" do
        assert_equal 3, described_class.copy(
          dlq_topic_name,
          target_topic_name: target_topic_name,
          partitions: [0],
          start_offset: 3,
          end_offset: 100
        )

        assert_equal %w[0-6 0-7 0-8], target_messages.map(&:raw_payload)
      end
    end

    context "when the admin reads uncommitted messages" do
      before { open_transaction(plain_before: 10, in_transaction: 5, plain_after: 5) }

      after { close_open_transaction }

      it "copies the messages of the open transaction too" do
        admin = described_class.new(kafka: { "isolation.level": "read_uncommitted" })

        thread = Thread.new do
          admin.copy(
            dlq_topic_name,
            target_topic_name: target_topic_name,
            partitions: [0],
            start_offset: 12,
            producer: PRODUCERS.regular
          )
        end

        assert_equal 8, thread.join(15) ? thread.value : nil
      end
    end

    context "when messages land in the dead letter queue during the copy" do
      # Copies have no key or partition, so a single partition keeps them all in one place
      let(:single_topic_name) { generate_topic_name }

      before do
        Karafka::Admin.create_topic(single_topic_name, 1, 1)

        PRODUCERS.regular.produce_many_sync(
          Array.new(3) { |i| { topic: single_topic_name, partition: 0, payload: i.to_s } }
        )
      end

      it "does not copy them without an end offset" do
        assert_equal 3, described_class.copy(single_topic_name, target_topic_name: single_topic_name, partitions: [0])

        assert_equal [0, 6], Karafka::Admin.read_watermark_offsets(single_topic_name, 0)
      end

      it "does not copy them with an end offset above the high watermark" do
        assert_equal 3, described_class.copy(
          single_topic_name,
          target_topic_name: single_topic_name,
          partitions: [0],
          end_offset: 100
        )

        assert_equal [0, 6], Karafka::Admin.read_watermark_offsets(single_topic_name, 0)
      end
    end

    context "when partitions repeat" do
      it "raises without dispatching" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.copy(dlq_topic_name, target_topic_name: target_topic_name, partitions: [0, 0])
        end
      end
    end

    context "when the admin has a custom kafka configuration" do
      let(:admin) { described_class.new(kafka: { "bootstrap.servers": "127.0.0.1:9092" }) }

      before do
        PRODUCERS.regular.produce_sync(topic: dlq_topic_name, partition: 0, payload: "0")
      end

      it "requires a producer" do
        error = assert_raises(Karafka::Errors::InvalidArgumentError) { admin.copy(dlq_topic_name, target_topic_name: target_topic_name) }

        assert_match(/producer/, error.message)
      end

      it "reads with the custom kafka configuration" do
        # A real topics admin, so the reads the copy makes on it work
        topics_admin = Karafka::Admin::Topics.new(
          kafka: { "bootstrap.servers": "127.0.0.1:9092" },
          external_client: nil
        )

        Karafka::Admin::Topics
          .expects(:new)
          .with { |kafka:, external_client:| kafka == { "bootstrap.servers": "127.0.0.1:9092" } && !external_client.nil? }
          .returns(topics_admin)

        admin.copy(dlq_topic_name, target_topic_name: target_topic_name, producer: PRODUCERS.regular)
      end

      it "streams with the custom kafka configuration" do
        iterator_args = [
          { dlq_topic_name => { 0 => 0 } },
          { settings: { "auto.offset.reset": "beginning", "bootstrap.servers": "127.0.0.1:9092" } }
        ]
        # The same instance the real call would build
        iterator = Karafka::Pro::Iterator.new(iterator_args.first, **iterator_args.last)

        Karafka::Pro::Iterator
          .expects(:new)
          .with(iterator_args.first, **iterator_args.last)
          .returns(iterator)

        admin.copy(dlq_topic_name, target_topic_name: target_topic_name, producer: PRODUCERS.regular)
      end

      it "copies with the given producer" do
        assert_equal 1, admin.copy(dlq_topic_name, target_topic_name: target_topic_name, producer: PRODUCERS.regular)
      end
    end

    context "when the start time is after the last message" do
      before do
        PRODUCERS.regular.produce_sync(topic: dlq_topic_name, partition: 0, payload: "0")
      end

      it "copies nothing" do
        assert_equal 0, described_class.copy(
          dlq_topic_name,
          target_topic_name: target_topic_name,
          start_offset: Time.now + 60
        )
      end
    end

    context "when the dead letter queue is empty" do
      it { assert_equal 0, described_class.copy(dlq_topic_name, target_topic_name: target_topic_name) }
    end

    context "when messages have the Pro DLQ source headers" do
      before do
        Karafka::Admin.create_topic(source_topic_name, 3, 1)

        PRODUCERS.regular.produce_sync(
          topic: dlq_topic_name,
          partition: 0,
          payload: "failed",
          key: "key",
          headers: {
            "user" => "value",
            "replay_count" => "2",
            "source_topic" => source_topic_name,
            "source_partition" => "2",
            "source_offset" => "7",
            "source_consumer_group" => "cg",
            "source_attempts" => "3",
            "source_trace_id" => "trace"
          }
        )
      end

      let(:source_messages) { Karafka::Admin.read_topic(source_topic_name, 2, 10, 0) }

      it "copies them to their source topic partition with original headers and key" do
        assert_equal 1, described_class.copy(dlq_topic_name)

        message = source_messages.first

        assert_equal 1, source_messages.size
        assert_equal "failed", message.raw_payload
        assert_equal "key", message.raw_key
        assert_equal({ "user" => "value", "replay_count" => "3" }, message.raw_headers)
      end

      it "copies them to the target topic when given" do
        assert_equal 1, described_class.copy(dlq_topic_name, target_topic_name: target_topic_name)

        assert_equal %w[key], target_messages.map(&:raw_key)
        assert_equal({ "user" => "value", "replay_count" => "3" }, target_messages.first.raw_headers)
        assert_empty source_messages
      end
    end

    context "when no target is given and a message has no source topic header" do
      before do
        PRODUCERS.regular.produce_sync(topic: dlq_topic_name, partition: 0, payload: "failed")
      end

      it "raises naming the message" do
        error = assert_raises(Karafka::Pro::Admin::DeadLetterQueues::Errors::SourceTopicMissingError) { described_class.copy(dlq_topic_name) }

        assert_equal "#{dlq_topic_name}/0/0", error.message
      end
    end

    context "when a custom producer is given" do
      let(:producer) { PRODUCERS.transactional }

      before do
        PRODUCERS.regular.produce_sync(topic: dlq_topic_name, partition: 0, payload: "0")

        {
          producer => producer_produce_many_sync_calls,
          Karafka.producer => karafka_producer_produce_many_sync_calls
        }.each do |object, calls|
          object.define_singleton_method(:produce_many_sync) do |*args|
            calls << args
            super(*args)
          end
        end
      end

      after do
        [producer, Karafka.producer].each do |object|
          object.singleton_class.remove_method(:produce_many_sync)
        end
      end

      it "dispatches with it" do
        described_class.copy(
          dlq_topic_name,
          target_topic_name: target_topic_name,
          producer: producer
        )

        assert_equal 1, producer_produce_many_sync_calls.size
        assert_equal [], karafka_producer_produce_many_sync_calls

        # The admin reads with `read_committed` and the commit can return before its marker is
        # written, so the copied message may not be visible yet. Poll until it is; the assertion
        # below still fails if it never arrives.
        payloads = []
        50.times do
          payloads = Karafka::Admin.read_topic(target_topic_name, 0, 100, 0).map(&:raw_payload)
          break if payloads == %w[0]

          sleep(0.1)
        end

        assert_equal %w[0], payloads
      end
    end
  end
end
