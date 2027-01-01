# frozen_string_literal: true

require "karafka/instrumentation/vendors/kubernetes/contracts/liveness_listener"

describe_current do
  let(:contract) { described_class.new }

  let(:data) { { statistics_ttl: 1_000 } }

  let(:result) { contract.call(data) }

  context "when statistics_ttl is a positive integer" do
    it { assert_predicate result, :success? }
  end

  context "when statistics_ttl is false" do
    before { data[:statistics_ttl] = false }

    it { assert_predicate result, :success? }
  end

  [nil, 0, -1, true, "15000", 1_000.0].each do |statistics_ttl|
    context "when statistics_ttl is #{statistics_ttl.inspect}" do
      before { data[:statistics_ttl] = statistics_ttl }

      it { refute_predicate result, :success? }

      it do
        assert_equal({ statistics_ttl: "must be false or a positive integer" }, result.errors)
      end
    end
  end

  context "when statistics_ttl is missing" do
    let(:data) { {} }

    it { refute_predicate result, :success? }

    it { assert_equal({ statistics_ttl: "must be present" }, result.errors) }
  end
end
