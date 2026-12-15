# frozen_string_literal: true

describe_current do
  let(:job) { described_class.new(executor) }
  let(:group_id) { SecureRandom.hex(6) }
  let(:client) { stub.responds_like_instance_of(Karafka::Connection::ShareGroups::Client) }
  let(:topic) { build(:routing_share_topic) }
  let(:coordinator) { Karafka::Processing::ShareGroups::Coordinator.new(topic, 0) }
  let(:executor) { Karafka::Processing::ShareGroups::Executor.new(group_id, client, coordinator) }

  it { assert_same false, job.non_blocking? }

  it { assert_equal :shutdown, described_class.action }

  describe "#before_schedule" do
    it "expect to run before_schedule_shutdown on the executor" do
      executor.expects(:before_schedule_shutdown).with { |*args| args.empty? }
      job.before_schedule
    end
  end

  describe "#call" do
    it "expect to run shutdown on the executor" do
      executor.expects(:shutdown).with { |*args| args.empty? }
      job.call
    end
  end
end
