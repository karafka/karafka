# frozen_string_literal: true

describe_current do
  let(:decorator) { described_class.new }

  it { assert_operator described_class, :<, Karafka::Core::Monitoring::StatisticsDecorator }

  describe "#call" do
    let(:statistics) { { "msg_count" => 1 } }

    it "decorates exactly like the base StatisticsDecorator" do
      assert_equal(
        {
          "msg_count" => 1,
          "msg_count_fd" => 0,
          "msg_count_d" => 0
        },
        decorator.call(statistics)
      )
    end
  end
end
