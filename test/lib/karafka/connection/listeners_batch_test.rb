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

  describe "share group guard" do
    let(:share_group) { Karafka::Routing::ShareGroups::Group.new("webhooks") }
    # The guard raises before any listener is built, so there is nothing to shut down
    let(:batch) { [] }

    before do
      Karafka::App.stubs(:subscription_groups).returns(
        share_group => [subscription_group]
      )
    end

    it "expect to refuse assembling listeners for share groups" do
      error = assert_raises(Karafka::Errors::ShareGroupsNotImplementedError) do
        described_class.new(jobs_queue)
      end

      assert_match(/webhooks/, error.message)
    end
  end
end
