# frozen_string_literal: true

describe_current do
  let(:buffer) { described_class.new }
  let(:yielded) { [] }

  describe "#last_polled_at" do
    it { assert_operator buffer.last_polled_at, :>, 0 }

    context "when polled" do
      before { buffer }

      it "expect to be newer then moment ago" do
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC) * 1_000

        assert_operator buffer.last_polled_at, :<, now

        buffer.polled

        assert_operator buffer.last_polled_at, :>, now
      end
    end
  end

  describe "#<<, #size and #each" do
    context "when there are no messages" do
      it { assert_equal 0, buffer.size }

      it "expect not to yield anything" do
        buffer.each { |*args| yielded << args }

        assert_empty yielded
      end
    end

    context "when there is a message" do
      # Minitest reserves `message`
      let(:buffered_message) { build(:messages_message) }

      before { buffer << buffered_message }

      it { assert_equal 1, buffer.size }

      it "expect to yield with messages from this topic partition" do
        buffer.each { |*args| yielded << args }

        assert_equal 1, yielded.size

        topic, partition, messages, eof, received_times = yielded.first

        assert_equal buffered_message.topic, topic
        assert_equal buffered_message.partition, partition
        assert_equal [buffered_message], messages
        assert_same false, eof
        assert_equal 1, received_times.size
        assert_kind_of Time, received_times.first
      end
    end

    context "when there is a message and eof after" do
      let(:buffered_message) { build(:messages_message) }

      before do
        buffer << buffered_message
        buffer.eof(buffered_message.topic, buffered_message.partition)
      end

      it { assert_equal 1, buffer.size }

      it "expect to yield with messages from this topic partition and eof" do
        buffer.each { |*args| yielded << args }

        assert_equal 1, yielded.size

        topic, partition, messages, eof, received_times = yielded.first

        assert_equal buffered_message.topic, topic
        assert_equal buffered_message.partition, partition
        assert_equal [buffered_message], messages
        assert_same true, eof
        assert_equal 1, received_times.size
        assert_kind_of Time, received_times.first
      end
    end

    context "when there is a message and eof before" do
      let(:buffered_message) { build(:messages_message) }

      before do
        buffer.eof(buffered_message.topic, buffered_message.partition)
        buffer << buffered_message
      end

      it { assert_equal 1, buffer.size }

      it "expect to yield with messages from this topic partition without eof" do
        buffer.each { |*args| yielded << args }

        assert_equal 1, yielded.size

        topic, partition, messages, eof, received_times = yielded.first

        assert_equal buffered_message.topic, topic
        assert_equal buffered_message.partition, partition
        assert_equal [buffered_message], messages
        assert_same false, eof
        assert_equal 1, received_times.size
        assert_kind_of Time, received_times.first
      end
    end

    context "when messages are added at different moments" do
      let(:buffered_message) { build(:messages_message) }

      it "expect to record the moment each of them was polled" do
        before_first = Time.now
        buffer.polled
        buffer << buffered_message
        sleep(0.02)
        between = Time.now
        buffer.polled
        buffer << buffered_message
        after_second = Time.now

        buffer.each do |_, _, _, _, received_times|
          assert_operator received_times[0], :>=, before_first
          assert_operator received_times[0], :<=, between
          assert_operator received_times[1], :>=, between
          assert_operator received_times[1], :<=, after_second
        end
      end
    end

    context "when messages are polled within 10 milliseconds" do
      let(:buffered_message) { build(:messages_message) }

      before { buffer.stubs(:monotonic_now).returns(1_000.0, 1_009.9) }

      it "expect to share one received time" do
        buffer.polled
        buffer << buffered_message
        buffer.polled
        buffer << buffered_message

        buffer.each do |_, _, _, _, received_times|
          assert_same received_times[0], received_times[1]
        end
      end
    end

    context "when messages are polled 10 milliseconds apart" do
      let(:buffered_message) { build(:messages_message) }

      before { buffer.stubs(:monotonic_now).returns(1_000.0, 1_010.0) }

      it "expect to record a new received time" do
        buffer.polled
        buffer << buffered_message
        buffer.polled
        buffer << buffered_message

        buffer.each do |_, _, _, _, received_times|
          refute_same received_times[0], received_times[1]
        end
      end
    end

    context "when there are messages from same partitions of the same topic" do
      let(:buffered_message) { build(:messages_message) }

      before { 3.times { buffer << buffered_message } }

      it { assert_equal 3, buffer.size }

      it "expect to yield with messages from this topic partition" do
        buffer.each { |*args| yielded << args }

        assert_equal 1, yielded.size

        topic, partition, messages, eof, received_times = yielded.first

        assert_equal buffered_message.topic, topic
        assert_equal buffered_message.partition, partition
        assert_equal [buffered_message, buffered_message, buffered_message], messages
        assert_same false, eof
        assert_equal 3, received_times.size
        received_times.each { |received_time| assert_kind_of Time, received_time }
      end
    end

    context "when there are messages from different partitions of the same topic" do
      let(:message1) do
        build(:messages_message, metadata: build(:messages_metadata, partition: 1))
      end
      let(:message2) do
        build(:messages_message, metadata: build(:messages_metadata, partition: 2))
      end

      before do
        buffer << message1
        buffer << message2
      end

      it { assert_equal 2, buffer.size }

      it "expect to yield with messages from given partitions separately" do
        buffer.each { |*args| yielded << args }

        assert_equal(
          [
            [message1.topic, message1.partition, [message1], false],
            [message2.topic, message2.partition, [message2], false]
          ],
          yielded.map { |args| args.first(4) }
        )

        yielded.each do |args|
          assert_equal 1, args[4].size
          assert_kind_of Time, args[4].first
        end
      end
    end

    context "when there are messages from same partitions of different topics" do
      let(:message1) do
        build(:messages_message, metadata: build(:messages_metadata, topic: 1))
      end
      let(:message2) do
        build(:messages_message, metadata: build(:messages_metadata, topic: 2))
      end

      before do
        buffer << message1
        buffer << message2
      end

      it { assert_equal 2, buffer.size }

      it "expect to yield with messages from given topics partitions separately" do
        buffer.each { |*args| yielded << args }

        assert_equal(
          [
            [message1.topic, message1.partition, [message1], false],
            [message2.topic, message2.partition, [message2], false]
          ],
          yielded.map { |args| args.first(4) }
        )

        yielded.each do |args|
          assert_equal 1, args[4].size
          assert_kind_of Time, args[4].first
        end
      end
    end
  end

  describe "#eof?" do
    let(:fetched) { build(:messages_message) }

    it { assert_same false, buffer.eof? }

    context "when a partition is marked as eof" do
      before do
        buffer << build(:messages_message)
        buffer.eof(fetched.topic, fetched.partition)
      end

      it { assert_same true, buffer.eof? }
    end

    context "when a message of the eof partition comes after its eof" do
      before do
        buffer.eof(fetched.topic, fetched.partition)
        buffer << fetched
      end

      it { assert_same false, buffer.eof? }
    end

    context "when a later partition stays at eof after the first one is cleared" do
      before do
        buffer.eof(fetched.topic, fetched.partition)
        buffer.eof(fetched.topic, fetched.partition + 1)
        buffer << fetched
      end

      it { assert_same true, buffer.eof? }
    end

    context "when there are many topics and none is at eof" do
      before do
        skip("GC allocation stats are not available") unless GC.stat.key?(:total_allocated_objects)

        10.times { |i| buffer << build(:kafka_fetched_message, topic: "topic#{i}") }
      end

      it "expect not to allocate per topic" do
        # Warm up, so one-time allocations are not counted
        buffer.eof?

        before = GC.stat(:total_allocated_objects)
        buffer.eof?

        assert_operator GC.stat(:total_allocated_objects) - before, :<, 10
      end
    end
  end

  describe "#clear" do
    before { buffer << build(:messages_message) }

    it "expect to change the size from 1 to 0" do
      assert_equal 1, buffer.size

      buffer.clear

      assert_equal 0, buffer.size
    end

    it "expect not to have anything to process after cleaning" do
      buffer.clear
      buffer.each { |*args| yielded << args }

      assert_empty yielded
    end
  end

  describe "#delete" do
    let(:message1) { build(:messages_message) }
    let(:message2) { build(:messages_message) }

    before { buffer << message1 }

    context "when given topic does not exist" do
      it "expect not to remove anything" do
        size = buffer.size
        buffer.delete("na", 0)

        assert_equal size, buffer.size
      end
    end

    context "when given partition does not exist" do
      it "expect not to remove anything" do
        size = buffer.size
        buffer.delete(message1.topic, 100)

        assert_equal size, buffer.size
      end
    end

    context "when given partition exists and is the only one" do
      it "expect change the buffer size to reflect the change" do
        size = buffer.size
        buffer.delete(message1.topic, 0)

        assert_equal size - 1, buffer.size
      end

      it "expect to completely remove the topic when no other partitions present" do
        buffer.delete(message1.topic, 0)
        buffer.each { |*args| yielded << args }

        assert_empty yielded
      end
    end

    context "when given partition exists and is not the only one" do
      let(:message2) do
        build(
          :messages_message,
          metadata: build(:messages_metadata, topic: message1.topic, partition: 1)
        )
      end

      before { buffer << message2 }

      it "expect change the buffer size to reflect the change" do
        size = buffer.size
        buffer.delete(message1.topic, 0)

        assert_equal size - 1, buffer.size
      end

      it "expect to recalculate the buffer size" do
        assert_equal 2, buffer.size

        buffer.delete(message1.topic, 0)

        assert_equal 1, buffer.size
      end

      it "expect not to mix the topics" do
        buffer.delete(message1.topic, 0)

        buffer.each do |topic, _, _|
          assert_equal message2.topic, topic
        end
      end

      it "expect not to mix partitions" do
        buffer.delete(message1.topic, 0)

        buffer.each do |_, partition, _|
          assert_equal message2.partition, partition
        end
      end

      it "expect not to mix messages in the buffer" do
        buffer.delete(message1.topic, 0)

        buffer.each do |_, _, messages|
          assert_equal [message2], messages
        end
      end
    end
  end

  describe "uniq!" do
    let(:message1) { build(:messages_message, topic: "test", partition: 0, offset: 0) }
    let(:message2) { build(:messages_message, topic: "test", partition: 0, offset: 1) }
    let(:message3) { build(:messages_message, topic: "test", partition: 0, offset: 2) }
    let(:message4) { build(:messages_message, topic: "test", partition: 0, offset: 3) }

    context "when we have same message twice for the same topic partition" do
      before do
        buffer << message1
        buffer << message2
        buffer << message1
        buffer << message3
        buffer << message4
      end

      it "expect to reduce the size by one" do
        size = buffer.size
        buffer.uniq!

        assert_equal size - 1, buffer.size
      end

      it "expect to maintain messages order" do
        buffer.uniq!

        buffer.each do |_, _, messages, _|
          assert_equal [message1, message2, message3, message4], messages
        end
      end

      it "expect to keep the received times of the first occurrences" do
        received_before = nil
        buffer.each { |_, _, _, _, received_times| received_before = received_times.dup }

        buffer.uniq!

        buffer.each do |_, _, _, _, received_times|
          assert_equal received_before.values_at(0, 1, 3, 4), received_times
        end
      end
    end

    context "when there are no duplicates" do
      before do
        buffer << message1
        buffer << message2
      end

      it "expect not to change the size" do
        size = buffer.size
        buffer.uniq!

        assert_equal size, buffer.size
      end

      it "expect not to change messages or their received times" do
        received_before = nil
        buffer.each { |_, _, _, _, received_times| received_before = received_times.dup }

        buffer.uniq!

        buffer.each do |_, _, messages, _, received_times|
          assert_equal [message1, message2], messages
          assert_equal received_before, received_times
        end
      end
    end
  end
end
