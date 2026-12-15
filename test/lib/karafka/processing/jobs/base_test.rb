# frozen_string_literal: true

describe_current do
  let(:job) { described_class.new }

  it { assert_nil described_class.action }

  describe "#non_blocking?" do
    it "expect all the newly created jobs to be blocking" do
      assert_same false, job.non_blocking?
    end
  end

  describe "#call" do
    it { assert_raises(NotImplementedError) { job.call } }
  end

  describe "#before_schedule" do
    it { assert_raises(NotImplementedError) { job.before_schedule } }
  end

  describe "#finished? and #finish!" do
    it { assert_same false, job.finished? }

    context "when job is finished" do
      before { job.finish! }

      it { assert_same true, job.finished? }
    end
  end
end
