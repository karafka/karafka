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

  describe "the not-yet-implemented acknowledgement API" do
    # Minitest reserves `message`
    let(:consumed_message) { stub }

    it "expect #mark_accepted to raise NotImplementedError" do
      assert_raises(NotImplementedError) { consumer.mark_accepted(consumed_message) }
    end

    it "expect #mark_released to raise NotImplementedError" do
      assert_raises(NotImplementedError) { consumer.mark_released(consumed_message) }
    end

    it "expect #mark_released with a delay to raise NotImplementedError" do
      assert_raises(NotImplementedError) { consumer.mark_released(consumed_message, delay: 1_000) }
    end

    it "expect #mark_rejected to raise NotImplementedError" do
      assert_raises(NotImplementedError) { consumer.mark_rejected(consumed_message) }
    end

    it "expect #extend_lock! to raise NotImplementedError" do
      assert_raises(NotImplementedError) { consumer.extend_lock!(consumed_message) }
    end
  end

  describe "consumer-group only API" do
    # Share consumers acknowledge individual records instead of committing partition offsets, so
    # the consumer-group offset/pause/seek/eof/revocation API must not be present.
    %i[
      pause resume seek seek_offset eofed? revoked? retrying? attempt retry_after_pause
      on_consume on_after_consume on_eofed on_revoked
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
