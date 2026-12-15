# frozen_string_literal: true

describe_current do
  let(:consumer) do
    instance = Class.new(Karafka::ShareConsumer).new
    instance.singleton_class.include(described_class)
    instance.client = client
    instance.coordinator = coordinator
    instance.messages = messages
    instance
  end

  let(:client) do
    stub(
      mark_as_accepted: true,
      mark_as_released: true,
      mark_as_rejected: true,
      commit: nil
    ).responds_like_instance_of(Karafka::Connection::ShareGroups::Client)
  end

  let(:topic) { build(:routing_share_topic) }
  let(:coordinator) { Karafka::Processing::ShareGroups::Coordinator.new(topic, 0) }
  let(:first) { build(:messages_message) }
  let(:second) { build(:messages_message) }
  let(:messages) do
    Karafka::Messages::Builders::Messages.call([first, second], topic, 0, Time.now)
  end

  describe "#handle_after_consume" do
    before { coordinator.increment(:consume) }

    context "when consumption succeeded" do
      before { coordinator.success!(consumer) }

      it "releases unacknowledged records by default (the topic default)" do
        client.expects(:mark_as_released).with(first).returns(true)
        client.expects(:mark_as_released).with(second).returns(true)

        consumer.handle_after_consume
      end

      it "flushes the acknowledgements asynchronously" do
        client.expects(:commit).with { |*args| args.empty? }

        consumer.handle_after_consume
      end

      context "when other consumers of the partition did not settle yet" do
        before { coordinator.increment(:consume) }

        it "leaves the flush to the last of them" do
          client.expects(:commit).never

          consumer.handle_after_consume
        end
      end

      context "when acknowledging fails" do
        before { client.stubs(:mark_as_released).raises(StandardError) }

        it "still flushes the acknowledgements" do
          client.expects(:commit)

          assert_raises(StandardError) { consumer.handle_after_consume }
        end
      end

      it "does not acknowledge again records the consumer already acknowledged" do
        client.expects(:mark_as_accepted).with(first).returns(true)
        client.expects(:mark_as_released).with(first).never
        client.expects(:mark_as_released).with(second).returns(true)

        consumer.mark_as_accepted(first)
        consumer.handle_after_consume
      end

      context "when the topic accepts unacknowledged records" do
        before { topic.acknowledgements(unacknowledged: :accept) }

        it "accepts them" do
          client.expects(:mark_as_accepted).with(first).returns(true)
          client.expects(:mark_as_accepted).with(second).returns(true)

          consumer.handle_after_consume
        end
      end
    end

    context "when consumption failed" do
      before do
        topic.acknowledgements(unacknowledged: :accept)
        coordinator.failure!(consumer, StandardError.new)
      end

      it "always releases unacknowledged records" do
        client.expects(:mark_as_released).with(first).returns(true)
        client.expects(:mark_as_released).with(second).returns(true)
        client.expects(:mark_as_accepted).never

        consumer.handle_after_consume
      end
    end
  end

  describe "#handle_before_consume" do
    it "starts tracking acknowledgements anew for the next batch" do
      consumer.mark_as_accepted(first)
      consumer.handle_before_consume

      assert_same true, consumer.mark_as_accepted(first)
    end
  end
end
