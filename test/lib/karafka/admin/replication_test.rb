# frozen_string_literal: true

describe_current do
  let(:topic_name) { "test-topic" }
  let(:mock_topic_info) do
    {
      partitions: [
        {
          partition_id: 0,
          replicas: [
            OpenStruct.new(node_id: 1),
            OpenStruct.new(node_id: 2)
          ]
        },
        {
          partition_id: 1,
          replicas: [
            OpenStruct.new(node_id: 2),
            OpenStruct.new(node_id: 3)
          ]
        }
      ]
    }
  end

  let(:mock_cluster_info) do
    OpenStruct.new(
      brokers: [
        OpenStruct.new(node_id: 1, host: "broker1", port: 9092),
        OpenStruct.new(node_id: 2, host: "broker2", port: 9092),
        OpenStruct.new(node_id: 3, host: "broker3", port: 9092),
        OpenStruct.new(node_id: 4, host: "broker4", port: 9092)
      ]
    )
  end

  let(:cluster_info_for_instance) do
    {
      brokers: [
        { node_id: 1, host: "broker1:9092" },
        { node_id: 2, host: "broker2:9092" },
        { node_id: 3, host: "broker3:9092" }
      ]
    }
  end

  let(:partitions_assignment) { { 0 => [1, 2, 3], 1 => [2, 3, 1] } }

  let(:plan_instance) do
    described_class.new(
      topic: topic_name,
      current_replication_factor: 2,
      target_replication_factor: 3,
      partitions_assignment: partitions_assignment,
      cluster_info: cluster_info_for_instance
    )
  end

  describe ".plan" do
    before do
      described_class
        .any_instance
        .stubs(:fetch_topic_info)
        .with(topic_name)
        .returns(mock_topic_info)
      described_class.any_instance.stubs(:fetch_cluster_info).returns(
        {
          brokers: mock_cluster_info.brokers.map do |broker|
            { node_id: broker.node_id, host: "#{broker.host}:#{broker.port}" }
          end
        }
      )
    end

    context "when increasing replication factor with automatic assignment" do
      let(:plan) { described_class.plan(topic: topic_name, to: 3) }

      it "returns a Replication object" do
        assert_kind_of described_class, plan
      end

      it "correctly identifies current and target replication factors" do
        assert_equal 2, plan.current_replication_factor
        assert_equal 3, plan.target_replication_factor
        assert_equal topic_name, plan.topic
      end

      it "generates partition assignments with additional replicas" do
        assignments = plan.partitions_assignment
        # Original replicas
        assert_includes assignments[0], 1
        assert_includes assignments[0], 2
        assert_equal 3, assignments[0].size # Now has 3 replicas
        # Original replicas
        assert_includes assignments[1], 2
        assert_includes assignments[1], 3
        assert_equal 3, assignments[1].size # Now has 3 replicas
      end

      it "generates valid reassignment JSON" do
        json_data = JSON.parse(plan.reassignment_json)
        assert_equal 1, json_data["version"]
        assert_kind_of Array, json_data["partitions"]
        assert_equal 2, json_data["partitions"].size

        partition_0 = json_data["partitions"].find { |p| p["partition"] == 0 }
        assert_equal topic_name, partition_0["topic"]
        assert_equal 3, partition_0["replicas"].size
      end

      it "includes execution commands" do
        commands = plan.execution_commands
        assert_includes commands, :generate
        assert_includes commands, :execute
        assert_includes commands, :verify

        assert_includes commands[:execute], "kafka-reassign-partitions.sh"
        assert_includes commands[:execute], "--execute"
      end

      it "provides step-by-step instructions" do
        assert_kind_of Array, plan.steps
        assert_includes plan.steps.join(" "), "export"
        assert_includes plan.steps.join(" "), "execute"
        assert_includes plan.steps.join(" "), "verify"
      end

      it "generates informative summary" do
        summary = plan.summary
        assert_includes summary, topic_name
        assert_includes summary, "Current replication factor: 2"
        assert_includes summary, "Target replication factor: 3"
        assert_includes summary, "Total partitions: 2"
      end
    end

    context "when target replication factor is not higher than current" do
      it "raises InvalidArgumentError for equal replication factor" do
        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.plan(topic: topic_name, to: 2)
        end
        assert_match(/target replication factor must be higher than current/, error.message)
      end

      it "raises InvalidArgumentError for lower replication factor" do
        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.plan(topic: topic_name, to: 1)
        end
        assert_match(/target replication factor must be higher than current/, error.message)
      end
    end

    context "when target replication factor exceeds available brokers" do
      it "raises InvalidArgumentError" do
        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.plan(topic: topic_name, to: 5)
        end
        assert_match(/target replication factor cannot exceed available broker count/, error.message)
      end
    end

    context "when using manual broker assignment" do
      let(:manual_brokers) do
        {
          0 => [1, 2, 3],
          1 => [2, 3, 4]
        }
      end

      let(:plan) { described_class.plan(topic: topic_name, to: 3, brokers: manual_brokers) }

      it "uses the specified broker assignments" do
        assert_equal manual_brokers, plan.partitions_assignment
      end

      it "returns a valid Replication object" do
        assert_kind_of described_class, plan
        assert_equal 3, plan.target_replication_factor
      end

      context "when manual assignment is missing partitions" do
        let(:incomplete_brokers) { { 0 => [1, 2, 3] } }

        it "raises InvalidArgumentError" do
          error = assert_raises(Karafka::Errors::InvalidArgumentError) do
            described_class.plan(topic: topic_name, to: 3, brokers: incomplete_brokers)
          end
          assert_match(/manual assignment missing partitions/, error.message)
        end
      end

      context "when manual assignment has wrong broker count" do
        let(:wrong_count_brokers) do
          {
            0 => [1, 2], # Only 2 brokers instead of 3
            1 => [2, 3, 4]
          }
        end

        it "raises InvalidArgumentError" do
          error = assert_raises(Karafka::Errors::InvalidArgumentError) do
            described_class.plan(topic: topic_name, to: 3, brokers: wrong_count_brokers)
          end
          assert_match(/partition broker count does not match target replication factor/, error.message)
        end
      end

      context "when manual assignment has duplicate brokers" do
        let(:duplicate_brokers) do
          {
            0 => [1, 2, 2],  # Broker 2 appears twice
            1 => [2, 3, 4]
          }
        end

        it "raises InvalidArgumentError" do
          error = assert_raises(Karafka::Errors::InvalidArgumentError) do
            described_class.plan(topic: topic_name, to: 3, brokers: duplicate_brokers)
          end
          assert_match(/partition has duplicate brokers/, error.message)
        end
      end

      context "when manual assignment references non-existent brokers" do
        let(:invalid_brokers) do
          {
            0 => [1, 2, 5],  # Broker 5 doesn't exist
            1 => [2, 3, 4]
          }
        end

        it "raises InvalidArgumentError" do
          error = assert_raises(Karafka::Errors::InvalidArgumentError) do
            described_class.plan(topic: topic_name, to: 3, brokers: invalid_brokers)
          end
          assert_match(/partition references non-existent brokers/, error.message)
        end
      end
    end
  end

  describe ".rebalance" do
    before do
      described_class
        .any_instance
        .stubs(:fetch_topic_info)
        .with(topic_name)
        .returns(mock_topic_info)
      described_class.any_instance.stubs(:fetch_cluster_info).returns(
        {
          brokers: mock_cluster_info.brokers.map do |broker|
            { node_id: broker.node_id, host: "#{broker.host}:#{broker.port}" }
          end
        }
      )
    end

    it "generates a rebalancing plan without changing replication factor" do
      plan = described_class.rebalance(topic: topic_name)

      assert_equal 2, plan.current_replication_factor
      assert_equal 2, plan.target_replication_factor
      assert_same true, plan.partitions_assignment.values.all? { |replicas| replicas.size == 2 }
    end
  end

  describe "#export_to_file" do
    let(:temp_file) { Tempfile.new(["reassignment", ".json"]) }

    after { temp_file.unlink }

    it "exports JSON to specified file" do
      file_path = plan_instance.export_to_file(temp_file.path)

      assert_equal temp_file.path, file_path
      assert_same true, File.exist?(temp_file.path)

      content = File.read(temp_file.path)
      json_data = JSON.parse(content)
      assert_equal 1, json_data["version"]
      assert_kind_of Array, json_data["partitions"]
    end
  end

  describe "#topics_to_move_json" do
    it "generates valid Kafka topics-to-move JSON format" do
      json_data = JSON.parse(plan_instance.topics_to_move_json)

      assert_equal({ "version" => 1, "topics" => [{ "topic" => topic_name }] }, json_data)
    end
  end

  describe "#export_topics_to_move_file" do
    let(:temp_file) { Tempfile.new(["topics_to_move", ".json"]) }

    after { temp_file.unlink }

    it "exports topics-to-move JSON to specified file" do
      file_path = plan_instance.export_topics_to_move_file(temp_file.path)

      assert_equal temp_file.path, file_path
      assert_same true, File.exist?(temp_file.path)

      json_data = JSON.parse(File.read(temp_file.path))
      assert_equal 1, json_data["version"]
      assert_equal [{ "topic" => topic_name }], json_data["topics"]
    end
  end

  describe "#summary" do
    it "provides comprehensive plan summary" do
      summary = plan_instance.summary

      assert_includes summary, "test-topic"
      assert_includes summary, "Current replication factor: 2"
      assert_includes summary, "Target replication factor: 3"
      assert_includes summary, "Total partitions: 2"
      assert_includes summary, "Available brokers: 3"
      assert_includes summary, "increase replication by adding 1 replica"
    end
  end

  describe "#reassignment_json" do
    it "generates valid Kafka reassignment JSON format" do
      json_data = JSON.parse(plan_instance.reassignment_json)

      assert_equal 1, json_data["version"]
      assert_includes json_data, "partitions"
      assert_kind_of Array, json_data["partitions"]
      assert_equal 2, json_data["partitions"].size

      partition_data = json_data["partitions"].first
      assert_includes partition_data, "topic"
      assert_includes partition_data, "partition"
      assert_includes partition_data, "replicas"
      assert_equal topic_name, partition_data["topic"]
      assert_kind_of Array, partition_data["replicas"]
    end
  end

  describe "#execution_commands" do
    it "provides all necessary Kafka commands" do
      commands = plan_instance.execution_commands

      assert_includes commands, :generate
      assert_includes commands, :execute
      assert_includes commands, :verify

      commands.each_value do |command|
        assert_includes command, "kafka-reassign-partitions.sh"
        assert_includes command, "--bootstrap-server"
      end

      assert_includes commands[:generate], "--topics-to-move-json-file"
      assert_includes commands[:generate], "--broker-list"
      assert_includes commands[:execute], "--reassignment-json-file"
      assert_includes commands[:verify], "--reassignment-json-file"
    end
  end

  describe "Karafka::Admin.plan_topic_replication" do
    before do
      described_class
        .any_instance
        .stubs(:fetch_topic_info)
        .with(topic_name)
        .returns(mock_topic_info)
      described_class.any_instance.stubs(:fetch_cluster_info).returns(
        {
          brokers: mock_cluster_info.brokers.map do |broker|
            { node_id: broker.node_id, host: "#{broker.host}:#{broker.port}" }
          end
        }
      )
    end

    it "delegates to Replication correctly" do
      result = Karafka::Admin.plan_topic_replication(topic: topic_name, replication_factor: 3)

      assert_kind_of described_class, result
      assert_equal topic_name, result.topic
      assert_equal 3, result.target_replication_factor
    end

    it "passes manual broker assignments when provided" do
      manual_brokers = { 0 => [1, 2, 3], 1 => [2, 3, 4] }

      result = Karafka::Admin.plan_topic_replication(
        topic: topic_name,
        replication_factor: 3,
        brokers: manual_brokers
      )

      assert_kind_of described_class, result
      assert_equal manual_brokers, result.partitions_assignment
    end
  end
end
