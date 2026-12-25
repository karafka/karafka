# frozen_string_literal: true

describe_current do
  let(:listener) { described_class.new }
  let(:titles) { [] }

  before { Process.stubs(:setproctitle).with { |*args| titles << args } }

  Karafka::Status::STATES.each_key do |state|
    describe "#on_app_#{state}" do
      let(:expected_title) { "karafka #{Karafka::App.config.client_id} (#{state})" }

      before { listener.public_send("on_app_#{state}", {}) }

      it { assert_includes titles, [expected_title] }
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end
end
