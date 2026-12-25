# frozen_string_literal: true

describe_current do
  let(:buffer) { described_class.new(subscription_group) }

  let(:subscription_group) { build(:routing_subscription_group) }
  let(:topic_name) { subscription_group.topics.first.name }
  let(:raw_messages_buffer) { Karafka::Connection::RawMessagesBuffer.new }
  let(:raw_message1) { build(:kafka_fetched_message, topic: topic_name) }
  let(:raw_message2) { build(:kafka_fetched_message, topic: topic_name) }

  describe "#size, #empty?, #each and #present?" do
    context "when there are no messages" do
      it { assert_equal 0, buffer.size }
      it { assert_same true, buffer.empty? }
      it { assert_same false, buffer.present?(topic_name, 0) }

      it "expect not to yield anything" do
        yielded = []
        buffer.each { |*args| yielded << args }

        assert_empty yielded
      end
    end

    context "when there are messages in the buffer" do
      let(:buffer_messages) do
        raw_messages_buffer << raw_message1
        raw_messages_buffer << raw_message2

        buffer.remap(raw_messages_buffer)

        messages = []
        buffer.each { |*args| messages << args }
        messages
      end

      before { buffer_messages }

      it { assert_equal 2, buffer.size }
      it { assert_same false, buffer.empty? }
      it { assert_equal topic_name, buffer_messages[0][0] }
      it { assert_equal 0, buffer_messages[0][1] }
      it { assert_kind_of Karafka::Messages::Message, buffer_messages[0][2][0] }
      it { assert_kind_of Karafka::Messages::Message, buffer_messages[0][2][1] }
      it { assert_same true, buffer.present?(topic_name, 0) }
      it { assert_same false, buffer.present?(topic_name, 10) }
    end
  end

  describe "#remap" do
    context "when buffer was empty" do
      before do
        raw_messages_buffer << raw_message1
        raw_messages_buffer << raw_message2
      end

      it "expect to add data to the buffer" do
        assert_equal 0, buffer.size

        buffer.remap(raw_messages_buffer)

        assert_equal 2, buffer.size
      end
    end

    context "when messages were received at different moments" do
      let(:received_times) { [] }

      before do
        raw_messages_buffer << raw_message1
        raw_messages_buffer << raw_message2
        raw_messages_buffer.each { |*, times| received_times.concat(times) }
      end

      it "expect to assign to each message the moment it was received" do
        buffer.remap(raw_messages_buffer)

        buffer.each do |_, _, messages, _, _|
          assert_equal received_times, messages.map(&:received_at)
        end
      end

      it "expect not to use the remap moment as the received moment" do
        sleep(0.01)
        remapped_at = Time.now
        buffer.remap(raw_messages_buffer)

        buffer.each do |_, _, messages, _, _|
          messages.each { |msg| assert_operator msg.received_at, :<, remapped_at }
        end
      end
    end

    context "when buffer was not empty" do
      let(:buffer_messages) do
        raw_messages_buffer << raw_message1

        buffer.remap(raw_messages_buffer)

        raw_messages_buffer.clear
        raw_messages_buffer << raw_message2

        buffer.remap(raw_messages_buffer)

        messages = []
        buffer.each { |*args| messages << args }
        messages
      end

      before { buffer_messages }

      it "expect to remove previous content before another remap" do
        size = buffer.size
        buffer.remap(raw_messages_buffer)

        assert_equal size, buffer.size
      end

      it { assert_equal topic_name, buffer_messages[0][0] }
      it { assert_equal 0, buffer_messages[0][1] }
      it { assert_kind_of Karafka::Messages::Message, buffer_messages[0][2][0] }
      it { assert_equal raw_message2.payload, buffer_messages[0][2][0].raw_payload }
      it { assert_nil buffer_messages[0][2][1] }
    end
  end
end
