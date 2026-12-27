# frozen_string_literal: true

describe_current do
  let(:partitioner) { described_class.new(subscription_group) }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:coordinator) { build(:processing_coordinator) }

  describe "#call" do
    let(:topic) { "topic-name" }
    let(:messages) { [build(:messages_message)] }

    it "expect to yield with 0 and input messages" do
      yields = []
      partitioner.call(topic, messages, coordinator) { |*args| yields << args }

      assert_equal [[0, messages]], yields
    end
  end
end
