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
  let(:produce_async_calls) { [] }
  let(:produce_many_sync_calls) { [] }

  let(:dispatcher) { described_class.new(topic, partition) }

  let(:prefix) { rand.to_s }
  let(:topic) { "#{prefix}messages" }
  let(:partition) { rand(100) }
  let(:producer) { Karafka.producer }
  let(:tracker) { Karafka::Pro::ScheduledMessages::Tracker.new }
  let(:serializer) { Karafka::Pro::ScheduledMessages::Serializer.new }
  let(:schema_version) { Karafka::Pro::ScheduledMessages::SCHEMA_VERSION }
  let(:key) { rand.to_s }

  let(:raw_headers) do
    {
      "special" => "header",
      "schedule_target_topic" => "target_topic",
      "schedule_target_partition" => 2,
      "schedule_target_key" => "4",
      "schedule_target_partition_key" => "pk"
    }
  end

  # Minitest reserves `message`
  let(:scheduled_message) do
    create(
      :messages_message,
      topic: topic,
      partition: partition,
      raw_key: key,
      raw_headers: raw_headers
    )
  end

  before do
    producer.stubs(:produce_async).with { |*args| produce_async_calls << args }
    producer.stubs(:produce_many_sync).with { |*args| produce_many_sync_calls << args }
    serializer.class.stubs(:new).returns(serializer)
  end

  # A delivery handle in its final state, successful unless an error is given
  def handle(error = nil)
    stub(pending?: false, create_result: Rdkafka::Producer::DeliveryReport.new(0, 0, topic, error))
  end

  # A delivery handle that was still waiting for its report when the batch failed
  def pending_handle
    stub(pending?: true, create_result: nil)
  end

  # A ProduceManyError the way WaterDrop raises it: `#cause` is the original failure and
  # `#dispatched` holds the handles of the messages that reached the broker, in message order
  def produce_many_error(handles, cause)
    raise cause
  rescue
    begin
      raise WaterDrop::Errors::ProduceManyError.new(handles, "produce failed")
    rescue WaterDrop::Errors::ProduceManyError => e
      e
    end
  end

  describe "#<<" do
    let(:buffer) { dispatcher.buffer }
    let(:piped) { buffer[0] }
    let(:tombstone) { buffer[1] }

    before { dispatcher << scheduled_message }

    it { assert_equal 2, buffer.size }
    it { assert_equal "target_topic", piped[:topic] }
    it { assert_equal 2, piped[:partition] }
    it { assert_equal "pk", piped[:partition_key] }
    it { assert_equal "4", piped[:key] }
    it { assert_equal topic, piped[:headers]["schedule_source_topic"] }
    it { assert_equal partition.to_s, piped[:headers]["schedule_source_partition"] }
    it { assert_equal scheduled_message.offset.to_s, piped[:headers]["schedule_source_offset"] }
    it { assert_equal scheduled_message.key, piped[:headers]["schedule_source_key"] }
    it { assert_equal topic, tombstone[:topic] }
    it { assert_equal partition, tombstone[:partition] }
    it { assert_nil tombstone[:payload] }
    it { assert_equal scheduled_message.key, tombstone[:key] }
    it { assert_equal "tombstone", tombstone[:headers]["schedule_source_type"] }
    it { assert_equal schema_version, tombstone[:headers]["schedule_schema_version"] }

    context "when key is not available" do
      let(:raw_headers) do
        {
          "special" => "header",
          "schedule_target_topic" => "target_topic",
          "schedule_target_partition" => 2,
          "schedule_target_partition_key" => "pk"
        }
      end

      before do
        buffer.clear
        dispatcher << scheduled_message
      end

      it { assert_same false, piped.key?(:key) }
    end
  end

  describe "#flush" do
    let(:message1) do
      create(:messages_message, topic: topic, partition: partition, raw_key: "k0", raw_headers: raw_headers, offset: 10)
    end

    let(:message2) do
      create(:messages_message, topic: topic, partition: partition, raw_key: "k1", raw_headers: raw_headers, offset: 11)
    end

    before { dispatcher << scheduled_message }

    it "expect to dispatch the target first and its tombstone only once the target is confirmed" do
      messages = dispatcher.buffer.dup
      yielded = []

      errors = []

      dispatcher.flush do |keys, chunk_errors|
        yielded << keys unless keys.empty?

        errors.concat(chunk_errors)
      end

      assert_equal [[messages[0]], [messages[1]]], produce_many_sync_calls.map(&:first)
      assert_equal [[key]], yielded
      assert_empty errors
      assert_empty dispatcher.buffer
    end

    it "expect to raise InvalidFlushError when called without a block" do
      error = assert_raises(Karafka::Pro::ScheduledMessages::Errors::InvalidFlushError) { dispatcher.flush }

      assert_match(/requires a block/, error.message)
    end

    context "when the producer is transactional" do
      before { producer.stubs(:transactional?).returns(true) }

      it "expect to dispatch the whole chunk in one call and yield each key once" do
        messages = dispatcher.buffer.dup
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        assert_equal [[messages]], produce_many_sync_calls
        assert_equal [[key]], yielded
        assert_empty errors
      end

      it "expect to raise and yield nothing when the transaction fails" do
        producer.stubs(:produce_many_sync).raises("boom")
        yielded = []

        error = assert_raises(RuntimeError) { dispatcher.flush { |keys, chunk_errors| yielded << keys unless keys.empty? } }

        assert_equal "boom", error.message
        assert_empty yielded
        assert_empty dispatcher.buffer
      end
    end

    context "when flush_batch_size is odd" do
      before do
        # 1 would split every single target/tombstone pair across its own chunk if the dispatcher
        # did not round up to an even chunk size
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(1)

        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2
      end

      it "expect never to split a message's target from its own tombstone across chunks" do
        yielded = []
        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?
        end

        assert_equal [[message1.key], [message2.key]], yielded
      end
    end

    context "when dispatching in multiple chunks" do
      before do
        # One message per chunk (each `<<` buffers a target + a tombstone => 2 entries)
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(2)

        # Reset the buffer seeded by the outer `before`
        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2
      end

      it "yields the keys of each chunk once it is confirmed delivered" do
        yielded = []
        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?
        end

        assert_equal [[message1.key], [message2.key]], yielded
      end

      it "reports the confirmed chunk before a later chunk's failure propagates" do
        # Chunk 1 target ok, chunk 1 tombstone ok, chunk 2 target raises
        producer.stubs(:produce_many_sync).returns(nil).then.returns(nil).then.raises("boom")

        yielded = []

        error = assert_raises(RuntimeError) { dispatcher.flush { |keys, chunk_errors| yielded << keys unless keys.empty? } }

        assert_equal "boom", error.message

        # Only the first, fully confirmed chunk is reported, so the consumer evicts just
        # those keys and does not re-dispatch them next tick
        assert_equal [[message1.key]], yielded

        # The not-yet-produced entries are dropped so the next tick (which re-buffers them from the
        # daily buffer) does not dispatch them twice
        assert_empty dispatcher.buffer
      end
    end

    context "when all target deliveries fail" do
      let(:delivery_failure) do
        produce_many_error(
          [handle(Rdkafka::RdkafkaError.new(10)), handle(Rdkafka::RdkafkaError.new(10))],
          Rdkafka::RdkafkaError.new(10)
        )
      end

      before do
        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure)
      end

      it "expect to produce no tombstones, yield nothing and report the error" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        assert_equal 1, produce_many_sync_calls.size
        assert_empty yielded
        assert_equal [delivery_failure], errors
        assert_empty dispatcher.buffer
      end
    end

    context "when only some target deliveries fail" do
      let(:delivery_failure) do
        produce_many_error(
          [handle, handle(Rdkafka::RdkafkaError.new(10))],
          Rdkafka::RdkafkaError.new(10)
        )
      end

      before do
        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure).then.returns(nil)
      end

      it "expect to tombstone and yield only the delivered schedule" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        targets, tombstones = produce_many_sync_calls.map(&:first)

        assert_equal 2, targets.size
        assert_equal [message1.key], tombstones.map { |message| message[:key] }
        assert_equal [[message1.key]], yielded
        assert_equal [delivery_failure], errors
      end
    end

    context "when the batch fails inline before all targets are dispatched" do
      let(:delivery_failure) { produce_many_error([handle], Rdkafka::RdkafkaError.new(10)) }

      before do
        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure).then.returns(nil)
      end

      it "expect to tombstone only the target that reached the broker" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        _targets, tombstones = produce_many_sync_calls.map(&:first)

        assert_equal [message1.key], tombstones.map { |message| message[:key] }
        assert_equal [[message1.key]], yielded
        assert_equal [delivery_failure], errors
      end
    end

    context "when a target handle is still pending when the batch fails" do
      let(:delivery_failure) do
        produce_many_error([handle, pending_handle], Rdkafka::AbstractHandle::WaitTimeoutError.new)
      end

      before do
        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure).then.returns(nil)
      end

      it "expect to tombstone only the delivered target" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        _targets, tombstones = produce_many_sync_calls.map(&:first)

        assert_equal [message1.key], tombstones.map { |message| message[:key] }
        assert_equal [[message1.key]], yielded
        assert_equal [delivery_failure], errors
      end
    end

    context "when the delivery wait times out" do
      let(:delivery_failure) { produce_many_error([pending_handle], Rdkafka::AbstractHandle::WaitTimeoutError.new) }

      before do
        # One message per chunk, so there is a next chunk that must not run
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(2)

        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure)
      end

      it "expect to stop the flush and not dispatch the next chunk" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        assert_equal 1, produce_many_sync_calls.size
        assert_empty yielded
        assert_equal [delivery_failure], errors
        assert_empty dispatcher.buffer
      end
    end

    context "when the broker reports a message timeout" do
      let(:delivery_failure) do
        produce_many_error([handle(Rdkafka::RdkafkaError.new(-192))], Rdkafka::RdkafkaError.new(-192))
      end

      before do
        # One message per chunk, so there is a next chunk that must not run
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(2)

        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure)
      end

      it "expect to stop the flush and not dispatch the next chunk" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        assert_equal 1, produce_many_sync_calls.size
        assert_empty yielded
        assert_equal [delivery_failure], errors
        assert_empty dispatcher.buffer
      end
    end

    context "when a chunk fails with a per-message rejection" do
      let(:delivery_failure) { produce_many_error([handle(Rdkafka::RdkafkaError.new(10))], Rdkafka::RdkafkaError.new(10)) }

      before do
        # One message per chunk, so there is a next chunk that must still run
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(2)

        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure).then.returns(nil)
      end

      it "expect to dispatch the next chunk" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        # Chunk 1 targets (failed), then chunk 2 targets and tombstones
        assert_equal 3, produce_many_sync_calls.size
        assert_equal [[message2.key]], yielded
        assert_equal [delivery_failure], errors
      end
    end

    context "when all tombstone deliveries fail" do
      let(:delivery_failure) { produce_many_error([handle(Rdkafka::RdkafkaError.new(10))], Rdkafka::RdkafkaError.new(10)) }

      before do
        dispatcher.buffer.clear
        dispatcher << message1

        producer.stubs(:produce_many_sync).returns(nil).then.raises(delivery_failure).then.returns(nil)
      end

      it "expect the next flush to send only the tombstone" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        assert_empty yielded
        assert_equal [delivery_failure], errors

        # The schedule stays in the daily buffer, so the next tick re-buffers it and only the
        # missing tombstone goes out
        dispatcher << message1
        produce_many_sync_calls.clear

        yielded = []
        errors = []
        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?
          errors.concat(chunk_errors)
        end

        assert_equal [[message1.key]], yielded
        assert_empty errors
        assert_equal 1, produce_many_sync_calls.size
        assert_equal [message1.key], produce_many_sync_calls.map(&:first).first.map { |message| message[:key] }
      end
    end

    context "when some tombstone deliveries fail" do
      let(:delivery_failure) do
        produce_many_error([handle, handle(Rdkafka::RdkafkaError.new(10))], Rdkafka::RdkafkaError.new(10))
      end

      before do
        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).returns(nil).then.raises(delivery_failure)
      end

      it "expect to yield only the key of the confirmed tombstone" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        assert_equal [[message1.key]], yielded
        assert_equal [delivery_failure], errors
      end
    end

    context "when a newer schedule re-uses the key of a delivered one" do
      let(:newer) do
        create(:messages_message, topic: topic, partition: partition, raw_key: "k0", raw_headers: raw_headers, offset: 20)
      end

      let(:delivery_failure) { produce_many_error([handle(Rdkafka::RdkafkaError.new(10))], Rdkafka::RdkafkaError.new(10)) }

      before do
        dispatcher.buffer.clear
        dispatcher << message1

        producer.stubs(:produce_many_sync).returns(nil).then.raises(delivery_failure).then.returns(nil)

        # First flush: the target is delivered but its tombstone fails
        dispatcher.flush { |_keys, _errors| nil }

        dispatcher << newer
        produce_many_sync_calls.clear
      end

      it "expect to send the new target" do
        yielded = []

        errors = []

        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?

          errors.concat(chunk_errors)
        end

        targets, tombstones = produce_many_sync_calls.map(&:first)

        assert_equal 2, produce_many_sync_calls.size
        assert_equal 1, targets.size
        assert_equal [newer.key], tombstones.map { |message| message[:key] }
        assert_equal [[newer.key]], yielded
        assert_empty errors
      end
    end

    context "when the batch fails inline on a message that is not the last" do
      let(:messages) do
        Array.new(5) do |i|
          create(
            :messages_message,
            topic: topic,
            partition: partition,
            raw_key: "k#{i}",
            raw_headers: raw_headers,
            offset: 10 + i
          )
        end
      end

      let(:rejection) { Rdkafka::RdkafkaError.new(-190) }
      let(:too_large) { Rdkafka::RdkafkaError.new(10) }
      let(:timeout) { Rdkafka::AbstractHandle::WaitTimeoutError.new("timed out") }
      let(:delivery_failure) { produce_many_error([handle], rejection) }
      # Order of the dispatches and waits that follow the failed batch
      let(:events) { [] }
      let(:yielded) { [] }
      let(:errors) { [] }

      before do
        dispatcher.buffer.clear
        messages.each { |message| dispatcher << message }

        # The first message is delivered and the second one rejected, so the last three are skipped
        producer.stubs(:produce_many_sync).raises(delivery_failure).then.returns(nil)
      end

      # Sets what `#produce_async` does for each skipped message: an error raised on the dispatch
      # or a handle
      def skipped_outcomes(*outcomes)
        expectation = producer.stubs(:produce_async)
        expectation.with { |message| events << [:dispatch, message[:headers]["schedule_source_key"]] }
        outcomes.each_with_index do |outcome, i|
          expectation = expectation.then if i.positive?
          expectation = outcome.is_a?(Exception) ? expectation.raises(outcome) : expectation.returns(outcome)
        end
      end

      # A handle of a skipped message, `#wait` raises the error if given
      def skipped_handle(error = nil)
        stub.tap do |result|
          expectation = result.stubs(:wait).with { |args| events << [:wait, args[:max_wait_timeout_ms]] }
          expectation.raises(error) if error
        end
      end

      def flush
        dispatcher.flush do |keys, chunk_errors|
          yielded << keys unless keys.empty?
          errors.concat(chunk_errors)
        end
      end

      def tombstone_keys
        produce_many_sync_calls.last.first.map { |message| message[:key] }
      end

      # A ProduceError the way WaterDrop raises it, with the original failure as the `#cause`
      def produce_error(cause)
        raise cause
      rescue
        begin
          raise WaterDrop::Errors::ProduceError, "produce failed"
        rescue WaterDrop::Errors::ProduceError => e
          e
        end
      end

      it "expect to dispatch all the skipped messages before waiting for any of them" do
        skipped_outcomes(skipped_handle, skipped_handle, skipped_handle)
        flush

        wait = [:wait, producer.config.max_wait_timeout]

        assert_equal [[:dispatch, "k2"], [:dispatch, "k3"], [:dispatch, "k4"], wait, wait, wait], events
        assert_equal [%w[k0 k2 k3 k4]], yielded
        assert_equal [delivery_failure], errors
      end

      it "expect not to repeat the batch for each further rejected message" do
        rejected = Array.new(2) { produce_error(rejection) }
        skipped_outcomes(rejected[0], rejected[1], skipped_handle)
        flush

        # One batch of the targets and one of the tombstones
        assert_equal 2, produce_many_sync_calls.size
        assert_equal 1, events.count { |type, _| type == :wait }
        assert_equal %w[k0 k4], tombstone_keys
        assert_equal [%w[k0 k4]], yielded
        assert_equal [delivery_failure, *rejected], errors
      end

      it "expect to keep the schedule of a skipped message that is not delivered" do
        skipped_outcomes(skipped_handle, skipped_handle(too_large), skipped_handle)
        flush

        assert_equal %w[k0 k2 k4], tombstone_keys
        assert_equal [%w[k0 k2 k4]], yielded
        assert_equal [delivery_failure, too_large], errors
      end

      it "expect to keep track of the messages in flight when a dispatch raises other error" do
        broken = StandardError.new("middleware")
        skipped_outcomes(skipped_handle, broken, skipped_handle)
        flush

        assert_equal [%w[k0 k2 k4]], yielded
        assert_equal [delivery_failure, broken], errors
      end

      it "expect to wait the full time only once when the delivery wait times out" do
        skipped_outcomes(skipped_handle(timeout), skipped_handle, skipped_handle)
        flush

        waits = events.last(3).map(&:last)

        assert_equal [producer.config.max_wait_timeout, 0, 0], waits
        assert_equal [%w[k0 k3 k4]], yielded
        assert_equal [delivery_failure, timeout], errors
      end

      it "expect to stop dispatching when the producer queue stays full" do
        full = produce_error(Rdkafka::RdkafkaError.new(-184))
        skipped_outcomes(skipped_handle, full, skipped_handle)
        flush

        assert_equal [[:dispatch, "k2"], [:dispatch, "k3"]], events.first(2)
        assert_equal [%w[k0 k2]], yielded
        assert_equal [delivery_failure, full], errors
      end

      it "expect not to dispatch the next chunk after a skipped message times out" do
        # All the five schedules of this chunk, so the sixth one is in the next chunk
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(10)
        dispatcher << scheduled_message

        skipped_outcomes(skipped_handle, skipped_handle, skipped_handle(timeout))
        flush

        assert_equal 2, produce_many_sync_calls.size
        assert_equal [%w[k0 k2 k3]], yielded
      end

      context "when the batch itself timed out" do
        let(:delivery_failure) { produce_many_error([pending_handle], timeout) }

        it "expect not to dispatch the skipped messages" do
          skipped_outcomes(skipped_handle, skipped_handle, skipped_handle)
          flush

          assert_empty events
          assert_empty yielded
          assert_equal [delivery_failure], errors
        end
      end
    end

    context "when the delivery wait of a tombstone times out" do
      let(:delivery_failure) { produce_many_error([pending_handle], Rdkafka::AbstractHandle::WaitTimeoutError.new) }

      before do
        # One message per chunk, so there is a next chunk that must not run
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(2)

        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).returns(nil).then.raises(delivery_failure).then.returns(nil)
      end

      it "expect not to dispatch the next chunk" do
        errors = []
        dispatcher.flush { |_keys, chunk_errors| errors.concat(chunk_errors) }

        assert_equal 2, produce_many_sync_calls.size
        assert_equal [delivery_failure], errors
      end
    end

    context "when the tombstones raise after some targets failed" do
      let(:delivery_failure) do
        produce_many_error(
          [handle, handle(Rdkafka::RdkafkaError.new(10))],
          Rdkafka::RdkafkaError.new(10)
        )
      end

      before do
        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure).then.raises("boom")
      end

      it "expect to report the target failure before the raise propagates" do
        errors = []

        assert_raises(RuntimeError) do
          dispatcher.flush { |_keys, chunk_errors| errors.concat(chunk_errors) }
        end

        assert_equal [delivery_failure], errors
      end
    end

    context "when a later chunk raises after an earlier chunk failed" do
      let(:delivery_failure) do
        produce_many_error([handle(Rdkafka::RdkafkaError.new(10))], Rdkafka::RdkafkaError.new(10))
      end

      before do
        # One message per chunk, so chunk 1 fails and chunk 2 raises
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(2)

        dispatcher.buffer.clear
        dispatcher << message1
        dispatcher << message2

        producer.stubs(:produce_many_sync).raises(delivery_failure).then.raises("boom")
      end

      it "expect to report the first chunk's error before the raise propagates" do
        errors = []

        assert_raises(RuntimeError) do
          dispatcher.flush do |_keys, chunk_errors|
            errors.concat(chunk_errors)
          end
        end

        assert_equal [delivery_failure], errors
      end
    end

    it "expect to send the target again when a fully dispatched schedule is flushed again" do
      # A completed schedule leaves no delivered entry behind, so a schedule re-buffered from
      # the daily buffer (e.g. on a topic that never reaches EOF) dispatches once more
      dispatcher.flush { |_keys, _errors| nil }

      produce_many_sync_calls.clear
      dispatcher << scheduled_message
      dispatcher.flush { |_keys, _errors| nil }

      assert_equal 2, produce_many_sync_calls.size
    end
  end

  describe "#evict" do
    let(:daily_buffer) { Karafka::Pro::ScheduledMessages::DailyBuffer.new }

    let(:due_headers) do
      raw_headers.merge(
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => Time.now.to_i
      )
    end

    let(:due_message) do
      create(
        :messages_message,
        topic: topic,
        partition: partition,
        raw_key: "k0",
        raw_headers: due_headers,
        offset: 10
      )
    end

    let(:delivery_failure) do
      produce_many_error([handle(Rdkafka::RdkafkaError.new(10))], Rdkafka::RdkafkaError.new(10))
    end

    # Leave the dispatcher with the target of due_message confirmed but its tombstone missing
    before do
      dispatcher.buffer.clear
      dispatcher << due_message

      producer.stubs(:produce_many_sync).returns(nil).then.raises(delivery_failure)

      dispatcher.flush { |_keys, _errors| nil }
    end

    it "expect to keep the entry of a schedule still buffered with the same offset" do
      daily_buffer << due_message

      dispatcher.evict(daily_buffer)

      produce_many_sync_calls.clear
      producer.stubs(:produce_many_sync).returns(nil)

      dispatcher << due_message
      dispatcher.flush { |_keys, _errors| nil }

      # Only the missing tombstone goes out: the confirmed target is not sent a second time
      assert_equal 1, produce_many_sync_calls.size
      tombstones = produce_many_sync_calls.map(&:first).first
      assert_equal [due_message.key], tombstones.map { |message| message[:key] }
    end

    it "expect to drop the entry of a schedule no longer buffered" do
      dispatcher.evict(daily_buffer)

      produce_many_sync_calls.clear
      producer.stubs(:produce_many_sync).returns(nil)

      dispatcher << due_message
      dispatcher.flush { |_keys, _errors| nil }

      # The schedule is unknown again, so its target goes out once more
      assert_equal 2, produce_many_sync_calls.size
    end

    it "expect to drop the entry when a newer schedule re-uses the key" do
      newer = create(
        :messages_message,
        topic: topic,
        partition: partition,
        raw_key: "k0",
        raw_headers: due_headers,
        offset: 20
      )

      daily_buffer << newer

      dispatcher.evict(daily_buffer)

      produce_many_sync_calls.clear
      producer.stubs(:produce_many_sync).returns(nil)

      dispatcher << newer
      dispatcher.flush { |_keys, _errors| nil }

      targets, = produce_many_sync_calls.map(&:first)

      assert_equal 2, produce_many_sync_calls.size
      assert_equal 1, targets.size
    end
  end

  describe "#state" do
    before do
      serializer.stubs(:state).with(tracker).returns(serializer_result)
      tracker.state = "loading"
    end

    let(:serializer_result) { rand.to_s }
    let(:expected) do
      {
        topic: "#{topic}_states",
        payload: serializer_result,
        key: "loading_state",
        partition: partition,
        headers: { "zlib" => "true" }
      }
    end

    it "expect to dispatch sync with proper details and to proper target topic partition" do
      dispatcher.state(tracker)

      assert_equal [[expected]], produce_async_calls
    end
  end
end
