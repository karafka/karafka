# frozen_string_literal: true

require "karafka/active_job/current_attributes"

describe_current do
  let(:contract) { described_class.new }

  let(:data) { { attributes: { "user_id" => 1 } } }

  context "when attributes are a hash" do
    it { assert_predicate contract.call(data), :success? }
  end

  context "when attributes are an empty hash" do
    before { data[:attributes] = {} }

    it { assert_predicate contract.call(data), :success? }
  end

  context "when attributes are missing" do
    before { data.delete(:attributes) }

    it { refute_predicate contract.call(data), :success? }
  end

  [nil, "x", [["user_id", 1]]].each do |attributes|
    context "when attributes are #{attributes.inspect}" do
      before { data[:attributes] = attributes }

      it { refute_predicate contract.call(data), :success? }
    end
  end
end
