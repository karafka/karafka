# frozen_string_literal: true

describe_current do
  let(:job) { described_class.new(executor, messages) }
  let(:group_id) { SecureRandom.hex(6) }
  let(:client) { stub.responds_like_instance_of(Karafka::Connection::ShareGroups::Client) }
  let(:topic) { build(:routing_share_topic) }
  let(:coordinator) { Karafka::Processing::ShareGroups::Coordinator.new(topic, 0) }
  let(:executor) { Karafka::Processing::ShareGroups::Executor.new(group_id, client, coordinator) }
  let(:messages) { [rand] }

  it { assert_same false, job.non_blocking? }

  it { assert_equal :consume, described_class.action }

  it { assert_equal messages, job.messages }

  describe "#before_schedule" do
    it "expect to run before_schedule_consume on the executor with messages" do
      executor.expects(:before_schedule_consume).with(messages)
      job.before_schedule
    end
  end

  describe "#before_call" do
    it "expect to run before_consume on the executor" do
      executor.expects(:before_consume).with { |*args| args.empty? }
      job.before_call
    end
  end

  describe "#call" do
    it "expect to run consume" do
      executor.expects(:consume)
      job.call
    end
  end

  describe "#after_call" do
    it "expect to run after_consume on the executor" do
      executor.expects(:after_consume).with { |*args| args.empty? }
      job.after_call
    end
  end
end
