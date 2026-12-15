# frozen_string_literal: true

describe_current do
  let(:job) { described_class.new(executor) }
  let(:executor) { build(:processing_executor) }
  let(:calls) { [] }

  before do
    executor.stubs(:revoked).with do |*args|
      calls << args
      true
    end

    job.call
  end

  it { assert_equal :revoked, described_class.action }

  it { assert_equal executor.id, job.id }
  it { assert_equal executor.group_id, job.group_id }
  it { assert_same false, job.non_blocking? }

  it "expect to run revoked on the executor" do
    assert_equal [[]], calls
  end

  describe "#before_schedule" do
    it "expect to run before_schedule_revoked on the executor" do
      executor.expects(:before_schedule_revoked)
      job.before_schedule
    end
  end
end
