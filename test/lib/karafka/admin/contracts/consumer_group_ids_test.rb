# frozen_string_literal: true

describe_current do
  let(:contract) { described_class.new }

  let(:result) { contract.call({ group_ids: group_ids }) }
  let(:utf8_result) { contract.call({ group_ids: group_ids, utf8: true }) }

  context "when all the ids are UTF-8 strings" do
    let(:group_ids) { %w[billing zażółć] }

    it { assert_predicate result, :success? }
    it { assert_predicate utf8_result, :success? }
  end

  context "when a UTF-8 id is tagged as BINARY" do
    let(:group_ids) { ["zażółć".b] }

    it { assert_predicate result, :success? }
    it { assert_predicate utf8_result, :success? }
  end

  context "when an id has bytes that are not valid UTF-8" do
    let(:group_ids) { ["billing", "zażółć".encode("ISO-8859-2")] }

    it { assert_predicate result, :success? }
    it { refute_predicate utf8_result, :success? }

    it do
      assert_equal(
        { group_ids: "must be an array of strings with valid UTF-8 bytes" },
        utf8_result.errors
      )
    end
  end

  context "when an id has a null byte" do
    let(:group_ids) { ["billing", "billing\0x"] }

    it { refute_predicate result, :success? }
    it { refute_predicate utf8_result, :success? }
    it { assert_equal({ group_ids: "must be an array of ids without null bytes" }, result.errors) }
  end

  context "when an id is encoded as UTF-16LE" do
    let(:group_ids) { ["billing".encode("UTF-16LE")] }

    it { refute_predicate result, :success? }
    it { refute_predicate utf8_result, :success? }
  end

  context "when an id is not a String" do
    let(:group_ids) { ["billing", :orders] }

    it { assert_predicate result, :success? }
    it { refute_predicate utf8_result, :success? }
  end

  context "when the ids are not an array" do
    let(:group_ids) { "billing" }

    it { refute_predicate result, :success? }
    it { refute_predicate utf8_result, :success? }
  end

  context "when the ids are missing" do
    let(:result) { contract.call({}) }

    it { refute_predicate result, :success? }
    it { refute_predicate contract.call({ utf8: true }), :success? }
  end
end
