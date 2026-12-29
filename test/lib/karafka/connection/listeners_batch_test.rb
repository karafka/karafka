# frozen_string_literal: true

describe_current do
  let(:batch) { described_class.new(jobs_queue) }

  let(:jobs_queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
  let(:consumer_group) { build(:routing_consumer_group) }
  let(:subscription_group) { build(:routing_subscription_group) }

  after { batch.each(&:shutdown) }

  describe "#each" do
    before do
      Karafka::App.stubs(:subscription_groups).returns(
        consumer_group => [subscription_group]
      )
    end

    it "expect to yield each listener" do
      batch.each do |listener|
        assert_kind_of Karafka::Connection::ConsumerGroups::Listener, listener
      end
    end
  end

  describe "share group dispatch" do
    let(:share_group) { Karafka::Routing::ShareGroups::Group.new("webhooks") }

    before do
      subscription_group.stubs(:group).returns(share_group)
      Karafka::App.stubs(:subscription_groups).returns(
        share_group => [subscription_group]
      )
    end

    it "expect to assemble share-group listeners for share groups" do
      refute_empty batch.to_a
      batch.each do |listener|
        assert_kind_of Karafka::Connection::ShareGroups::Listener, listener
      end
    end
  end
end
