# frozen_string_literal: true

describe_current do
  let(:scheduler) { described_class.new(queue) }
  let(:queue) { [] }
  let(:jobs_array) { [] }

  %i[
    on_schedule_consumption
    on_schedule_revocation
    on_schedule_shutdown
    on_schedule_idle
  ].each do |action|
    describe "##{action}" do
      let(:schedule) { scheduler.public_send(action, jobs_array) }

      context "when there are no messages" do
        it "expect not to schedule anything" do
          schedule

          assert_empty queue
        end
      end

      context "when there are jobs" do
        let(:jobs_array) do
          [
            Karafka::Processing::ConsumerGroups::Jobs::Consume.new(nil, []),
            Karafka::Processing::ConsumerGroups::Jobs::Consume.new(nil, []),
            Karafka::Processing::ConsumerGroups::Jobs::Consume.new(nil, []),
            Karafka::Processing::ConsumerGroups::Jobs::Consume.new(nil, [])
          ]
        end

        it "expect to schedule in the fifo order" do
          schedule

          assert_equal jobs_array, queue
        end
      end
    end
  end

  describe "#manage" do
    it { scheduler.on_manage }
  end

  describe "#clear" do
    it { scheduler.on_clear(rand.to_s) }
  end
end
