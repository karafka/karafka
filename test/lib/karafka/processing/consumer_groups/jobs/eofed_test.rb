# frozen_string_literal: true

describe_current do
  let(:job) { described_class.new(executor) }
  let(:executor) { build(:processing_executor) }
  let(:calls) { [] }

  before do
    executor.stubs(:eofed).with do |*args|
      calls << args
      true
    end

    job.call
  end

  it { assert_equal :eofed, described_class.action }

  it { assert_equal executor.id, job.id }
  it { assert_equal executor.group_id, job.group_id }
  it { assert_same false, job.non_blocking? }

  it "expect to run eofed on the executor" do
    assert_equal 1, calls.size
  end

  describe "#before_schedule" do
    it "expect to run before_schedule_eofed on the executor" do
      executor.expects(:before_schedule_eofed)
      job.before_schedule
    end
  end

  describe "#wrap" do
    let(:fresh_job) { described_class.new(executor) }
    let(:coordinator) { executor.coordinator }

    it "expect to release the job when user code prevented the call" do
      coordinator.increment(:eofed)
      executor.stubs(:wrap)
      fresh_job.wrap { fresh_job.call }

      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) { coordinator.decrement(:eofed) }
    end

    it "expect to release the job and re-raise when user code raised" do
      coordinator.increment(:eofed)
      executor.stubs(:wrap).raises(StandardError, 'user error')

      error = assert_raises(StandardError) { fresh_job.wrap { fresh_job.call } }

      assert_equal 'user error', error.message
      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) { coordinator.decrement(:eofed) }
    end

    it "expect to release the job and re-raise a non-standard error raised by user code" do
      coordinator.increment(:eofed)
      executor.stubs(:wrap).raises(NotImplementedError)

      assert_raises(NotImplementedError) { fresh_job.wrap { fresh_job.call } }

      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) { coordinator.decrement(:eofed) }
    end

    it "expect not to release the job when the call did run" do
      coordinator.increment(:eofed)
      executor.stubs(:wrap).yields
      fresh_job.wrap { fresh_job.call }

      assert_equal 0, coordinator.decrement(:eofed)
    end

    it "expect not to release the job again when the call ran and raised" do
      coordinator.increment(:eofed)
      executor.stubs(:wrap).yields
      executor.stubs(:eofed).raises(NotImplementedError)

      assert_raises(NotImplementedError) { fresh_job.wrap { fresh_job.call } }

      assert_equal 0, coordinator.decrement(:eofed)
    end
  end
end
