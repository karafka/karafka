# frozen_string_literal: true

describe_current do
  let(:job) { described_class.new(executor) }
  let(:executor) { build(:processing_executor) }
  let(:calls) { [] }

  before do
    executor.stubs(:idle).with do |*args|
      calls << args
      true
    end

    job.call
  end

  it { assert_equal :idle, described_class.action }

  it { assert_equal executor.id, job.id }
  it { assert_equal executor.group_id, job.group_id }
  it { assert_same false, job.non_blocking? }

  it "expect to run idle on the executor" do
    assert_equal 1, calls.size
  end

  describe "#before_schedule" do
    it "expect to run before_schedule_idle on the executor" do
      executor.expects(:before_schedule_idle)
      job.before_schedule
    end
  end

  describe "#wrap" do
    let(:fresh_job) { described_class.new(executor) }

    before { calls.clear }

    it "expect to run idle when user code prevented the call" do
      executor.stubs(:wrap)
      fresh_job.wrap { fresh_job.call }

      assert_equal 1, calls.size
    end

    it "expect to run idle and re-raise when user code raised" do
      executor.stubs(:wrap).raises(StandardError, "user error")

      error = assert_raises(StandardError) { fresh_job.wrap { fresh_job.call } }

      assert_equal "user error", error.message
      assert_equal 1, calls.size
    end

    it "expect to run idle and re-raise a non-standard error raised by user code" do
      executor.stubs(:wrap).raises(NotImplementedError)

      assert_raises(NotImplementedError) { fresh_job.wrap { fresh_job.call } }

      assert_equal 1, calls.size
    end

    it "expect not to run idle twice" do
      executor.stubs(:wrap).yields
      fresh_job.wrap { fresh_job.call }

      assert_equal 1, calls.size
    end

    it "expect not to run idle again when the call ran and raised" do
      executor.stubs(:wrap).yields
      executor.expects(:idle).once.raises(NotImplementedError)

      assert_raises(NotImplementedError) { fresh_job.wrap { fresh_job.call } }
    end
  end
end
