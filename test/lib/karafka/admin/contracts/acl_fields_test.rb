# frozen_string_literal: true

describe_current do
  let(:contract) { described_class.new }

  let(:result) { contract.call({ resource_name: "topic", principal: "User:*", host: "*" }) }

  context "when no field has a null byte" do
    it { assert_predicate result, :success? }
  end

  context "when the nullable fields are nil" do
    let(:result) { contract.call({ resource_name: nil, principal: nil, host: "*" }) }

    it { assert_predicate result, :success? }
  end

  context "when the resource name has a null byte" do
    let(:result) { contract.call({ resource_name: "topic\0x", principal: "User:*", host: "*" }) }

    it { refute_predicate result, :success? }
    it { assert_equal({ resource_name: "must be a name without a null byte" }, result.errors) }
  end

  context "when the principal has a null byte" do
    let(:result) { contract.call({ resource_name: "topic", principal: "User:alice\0x", host: "*" }) }

    it { refute_predicate result, :success? }
    it { assert_equal({ principal: "must be a name without a null byte" }, result.errors) }
  end

  context "when the host has a null byte" do
    let(:result) { contract.call({ resource_name: "topic", principal: "User:*", host: "*\0x" }) }

    it { refute_predicate result, :success? }
    it { assert_equal({ host: "must be a name without a null byte" }, result.errors) }
  end
end
