# frozen_string_literal: true

describe_current do
  let(:job) { described_class.new(executor, messages) }
  let(:executor) { build(:processing_executor) }
  let(:messages) { [rand] }

  it { assert_same false, job.non_blocking? }

  it { assert_equal :consume, described_class.action }

  describe "#before_schedule" do
    it "expect to run before_schedule_consume on the executor with time and messages" do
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
