# frozen_string_literal: true

describe_current do
  let(:consumer) { described_class.new }

  describe "hierarchy and introspection" do
    it { assert_operator described_class, :<, Karafka::Consumers::Base }
    it { refute_kind_of Karafka::Consumers::ConsumerGroup, consumer }

    it "expect Karafka::ShareConsumer to alias this class as the user-facing primitive" do
      assert_same described_class, Karafka::ShareConsumer
    end

    it "expect to report the share group type" do
      assert_equal :share, consumer.group_type
      assert_predicate consumer, :share_group?
      refute_predicate consumer, :consumer_group?
    end
  end

  describe "the acknowledgement API" do
    # Minitest reserves `message`
    let(:consumed_message) { build(:messages_message) }
    let(:client) do
      stub(
        mark_as_accepted: true,
        mark_as_released: true,
        mark_as_rejected: true,
        commit!: nil
      ).responds_like_instance_of(Karafka::Connection::ShareGroups::Client)
    end

    before { consumer.client = client }

    describe "async (flushed on the next commit)" do
      it "expect #mark_as_accepted to accept the message via the client" do
        client.expects(:mark_as_accepted).with(consumed_message).returns(true)
        consumer.mark_as_accepted(consumed_message)
      end

      it "expect #mark_as_released to release the message via the client" do
        client.expects(:mark_as_released).with(consumed_message).returns(true)
        consumer.mark_as_released(consumed_message)
      end

      it "expect #mark_as_rejected to reject the message via the client" do
        client.expects(:mark_as_rejected).with(consumed_message).returns(true)
        consumer.mark_as_rejected(consumed_message)
      end

      it "expect to return true when acknowledging" do
        assert_same true, consumer.mark_as_accepted(consumed_message)
      end
    end

    describe "sync acknowledgement outcome" do
      let(:partition) { Rdkafka::Consumer::Partition.new(consumed_message.partition, nil, error) }
      let(:result) do
        stub(to_h: { consumed_message.topic => [partition] })
          .responds_like_instance_of(Rdkafka::Consumer::TopicPartitionList)
      end

      before { client.stubs(:commit!).returns(result) }

      describe "when the broker accepted the acknowledgements" do
        let(:error) { 0 }

        it { assert_same true, consumer.mark_as_accepted!(consumed_message) }
      end

      describe "when the broker rejected the acknowledgements (lock expired)" do
        let(:error) { 121 }

        it { assert_same false, consumer.mark_as_accepted!(consumed_message) }
      end

      describe "when there was nothing to flush" do
        let(:result) { nil }
        let(:error) { 0 }

        it { assert_same true, consumer.mark_as_accepted!(consumed_message) }
      end
    end

    describe "when the client did not acknowledge (closed or record not acquired)" do
      before { client.stubs(:mark_as_accepted).returns(false).then.returns(true) }

      it { assert_same false, consumer.mark_as_accepted(consumed_message) }

      it "expect not to consider the message acknowledged" do
        consumer.mark_as_accepted(consumed_message)

        assert_same true, consumer.mark_as_accepted(consumed_message)
      end
    end

    describe "acknowledging the same message twice" do
      before { consumer.mark_as_accepted(consumed_message) }

      it "expect not to acknowledge it again and to return false" do
        client.expects(:mark_as_released).never
        client.expects(:mark_as_rejected).never
        client.expects(:commit!).never

        assert_same false, consumer.mark_as_released(consumed_message)
        assert_same false, consumer.mark_as_rejected!(consumed_message)
      end

      it "expect to allow acknowledging it again in the next batch" do
        consumer.singleton_class.include(Karafka::Processing::ShareGroups::Strategies::Default)
        consumer.handle_before_consume

        assert_same true, consumer.mark_as_released(consumed_message)
      end
    end

    describe "sync (flushed immediately)" do
      let(:flush) { sequence("flush") }

      it "expect #mark_as_accepted! to accept and commit synchronously" do
        client.expects(:mark_as_accepted).with(consumed_message).returns(true).in_sequence(flush)
        client.expects(:commit!).in_sequence(flush)
        consumer.mark_as_accepted!(consumed_message)
      end

      it "expect #mark_as_released! to release and commit synchronously" do
        client.expects(:mark_as_released).with(consumed_message).returns(true).in_sequence(flush)
        client.expects(:commit!).in_sequence(flush)
        consumer.mark_as_released!(consumed_message)
      end

      it "expect #mark_as_rejected! to reject and commit synchronously" do
        client.expects(:mark_as_rejected).with(consumed_message).returns(true).in_sequence(flush)
        client.expects(:commit!).in_sequence(flush)
        consumer.mark_as_rejected!(consumed_message)
      end
    end
  end

  describe "not-yet-available API" do
    # Delayed release and lock extension (RENEW) are Pro/future features and are intentionally
    # absent from the core share consumer rather than present as raising stubs.
    %i[extend_lock! renew].each do |method_name|
      it "expect not to respond to :#{method_name}" do
        refute_respond_to consumer, method_name
      end
    end
  end

  describe "consumer-group only API" do
    # Share consumers acknowledge individual records instead of committing partition offsets, so
    # the consumer-group offset/pause/seek/eof/revocation API must not be present.
    %i[
      pause resume seek seek_offset eofed? revoked? retrying? attempt retry_after_pause
      on_eofed on_revoked
    ].each do |method_name|
      it "expect not to respond to :#{method_name}" do
        refute_respond_to consumer, method_name
      end
    end
  end

  describe "#consume" do
    it "expect the inherited stub to raise NotImplementedError" do
      assert_raises(NotImplementedError) { consumer.send(:consume) }
    end
  end
end
