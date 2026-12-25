# frozen_string_literal: true

require "karafka/instrumentation/vendors/appsignal/errors_listener"

describe_current do
  let(:listener) { described_class.new }

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end
end
