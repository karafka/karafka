# frozen_string_literal: true

require "karafka/instrumentation/vendors/kubernetes/swarm_liveness_listener"

# This is fully covered in the integration suite
describe_current do
  let(:listener) { described_class.new }

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end
end
