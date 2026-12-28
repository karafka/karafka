# frozen_string_literal: true

describe Karafka::Declaratives::Contracts::Topic do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      declaratives: {
        active: true,
        partitions: 1,
        replication_factor: 2,
        details: {},
        bootstrap_servers: nil
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when active flag is false" do
    before { config[:declaratives][:active] = false }

    it { assert_predicate check, :success? }
  end

  context "when there are not enough partitions" do
    before { config[:declaratives][:partitions] = 0 }

    it { refute_predicate check, :success? }
  end

  context "when replication_factor is not positive" do
    before { config[:declaratives][:replication_factor] = 0 }

    it { refute_predicate check, :success? }
  end

  context "when details are not a hash" do
    before { config[:declaratives][:details] = 0 }

    it { refute_predicate check, :success? }
  end

  context "when details are a hash with non-symbol keys" do
    before { config[:declaratives][:details] = { "test" => 1 } }

    it { refute_predicate check, :success? }
  end

  context "when bootstrap_servers is a non-empty string" do
    before { config[:declaratives][:bootstrap_servers] = "127.0.0.1:9092" }

    it { assert_predicate check, :success? }
  end

  context "when bootstrap_servers is an empty string" do
    before { config[:declaratives][:bootstrap_servers] = "" }

    it { refute_predicate check, :success? }
  end

  context "when bootstrap_servers is an integer" do
    before { config[:declaratives][:bootstrap_servers] = 9092 }

    it { refute_predicate check, :success? }
  end

  context "when bootstrap_servers is false" do
    before { config[:declaratives][:bootstrap_servers] = false }

    it { refute_predicate check, :success? }
  end
end
