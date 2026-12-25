# frozen_string_literal: true

describe_current do
  let(:contract) { described_class.new }

  let(:base_config) do
    {
      topic: "test-topic",
      to: 3
    }
  end

  let(:topic_info) do
    {
      partitions: [
        { partition_id: 0 },
        { partition_id: 1 }
      ]
    }
  end

  let(:cluster_info) do
    {
      brokers: [
        { node_id: 1 },
        { node_id: 2 },
        { node_id: 3 },
        { node_id: 4 }
      ]
    }
  end

  let(:config) do
    base_config.merge(
      current_rf: 2,
      broker_count: 4,
      topic_info: topic_info,
      cluster_info: cluster_info
    )
  end

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }

    context "with manual broker assignment" do
      let(:config_with_brokers) do
        config.merge(brokers: { 0 => [1, 2, 3], 1 => [2, 3, 4] })
      end

      it { assert_predicate contract.call(config_with_brokers), :success? }
    end
  end

  context "when topic is invalid" do
    context "when topic is empty" do
      let(:config) { base_config.merge(topic: "") }

      it { refute_predicate contract.call(config), :success? }
    end

    context "when topic is not a string" do
      let(:config) { base_config.merge(topic: 123) }

      it { refute_predicate contract.call(config), :success? }
    end
  end

  context "when to (target replication factor) is invalid" do
    context "when to is not an integer" do
      let(:config) { base_config.merge(to: "three") }

      it { refute_predicate contract.call(config), :success? }
    end

    context "when to is less than 1" do
      let(:config) { base_config.merge(to: 0) }

      it { refute_predicate contract.call(config), :success? }
    end
  end

  context "when target replication factor is not higher than current" do
    let(:config) { base_config.merge(current_rf: 2, to: 2) }

    it { refute_predicate contract.call(config), :success? }

    it "includes the correct error message" do
      result = contract.call(config)

      assert_equal(
        "target replication factor must be higher than current",
        result.errors.to_h[:to]
      )
    end
  end

  context "when target replication factor exceeds available brokers" do
    let(:config) { base_config.merge(broker_count: 2, to: 3) }

    it { refute_predicate contract.call(config), :success? }

    it "includes the correct error message" do
      result = contract.call(config)

      assert_equal(
        "target replication factor cannot exceed available broker count",
        result.errors.to_h[:to]
      )
    end
  end

  context "when brokers parameter is invalid" do
    context "when brokers is not a hash" do
      let(:config) { base_config.merge(brokers: "invalid") }

      it { refute_predicate contract.call(config), :success? }
    end
  end

  context "when manual broker assignment is invalid" do
    let(:config_with_validation_data) do
      config.merge(brokers: invalid_brokers)
    end

    context "when missing partitions" do
      let(:invalid_brokers) { { 0 => [1, 2, 3] } } # Missing partition 1

      it { refute_predicate contract.call(config_with_validation_data), :success? }

      it "includes the correct error message" do
        result = contract.call(config_with_validation_data)

        assert_equal "manual assignment missing partitions", result.errors.to_h[:brokers]
      end
    end

    context "when partition does not exist" do
      # Partition 5 doesn't exist
      let(:invalid_brokers) { { 0 => [1, 2, 3], 1 => [2, 3, 4], 5 => [1, 2, 3] } }

      it { refute_predicate contract.call(config_with_validation_data), :success? }

      it "includes the correct error message" do
        result = contract.call(config_with_validation_data)

        assert_equal "partition does not exist in topic", result.errors.to_h[:brokers]
      end
    end

    context "when broker count does not match target replication factor" do
      # Partition 0 has 2 brokers, should be 3
      let(:invalid_brokers) { { 0 => [1, 2], 1 => [2, 3, 4] } }

      it { refute_predicate contract.call(config_with_validation_data), :success? }

      it "includes the correct error message" do
        result = contract.call(config_with_validation_data)

        assert_equal(
          "partition broker count does not match target replication factor",
          result.errors.to_h[:brokers]
        )
      end
    end

    context "when partition has duplicate brokers" do
      # Partition 0 has duplicate broker 2
      let(:invalid_brokers) { { 0 => [1, 2, 2], 1 => [2, 3, 4] } }

      it { refute_predicate contract.call(config_with_validation_data), :success? }

      it "includes the correct error message" do
        result = contract.call(config_with_validation_data)

        assert_equal "partition has duplicate brokers", result.errors.to_h[:brokers]
      end
    end

    context "when partition references non-existent brokers" do
      let(:invalid_brokers) { { 0 => [1, 2, 5], 1 => [2, 3, 4] } } # Broker 5 doesn't exist

      it { refute_predicate contract.call(config_with_validation_data), :success? }

      it "includes the correct error message" do
        result = contract.call(config_with_validation_data)

        assert_equal "partition references non-existent brokers", result.errors.to_h[:brokers]
      end
    end
  end

  context "when brokers is nil (automatic assignment)" do
    let(:config) { base_config.merge(brokers: nil) }

    it { assert_predicate contract.call(config), :success? }
  end
end
