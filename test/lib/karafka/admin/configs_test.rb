# frozen_string_literal: true

describe_current do
  let(:topic_name) { generate_topic_name }

  describe "#describe" do
    let(:result) { described_class.describe(*resources) }

    context "when we want to describe only one existing broker" do
      let(:resources) { [described_class::Resource.new(type: :broker, name: "1")] }

      # We check it that way not to may a lot of requests to Kafka
      it do
        assert_equal 1, result.size
        assert_equal :broker, result.first.type
        assert_equal "1", result.first.name
        assert_operator result.first.configs.size, :>, 50
        assert_equal "unclean.leader.election.enable", result.first.configs.last.name
        assert_equal "false", result.first.configs.last.value
        assert_same true, result.first.configs.last.default?
        assert_same false, result.first.configs.last.read_only?
        assert_same false, result.first.configs.last.sensitive?
        assert_same false, result.first.configs.last.synonym?
        refute_empty result.first.configs.last.synonyms
      end
    end

    context "when we want to describe only one existing topic" do
      let(:resources) { [described_class::Resource.new(type: :topic, name: topic_name)] }

      before { Karafka::Admin.create_topic(topic_name, 2, 1) }

      # We check it that way not to may a lot of requests to Kafka and not to create several
      # topics just to run those specs
      it do
        assert_equal 1, result.size
        assert_equal :topic, result.first.type
        assert_equal topic_name, result.first.name
        assert_operator result.first.configs.size, :>, 20
        assert_equal "unclean.leader.election.enable", result.first.configs.last.name
        assert_equal "false", result.first.configs.last.value
        assert_same true, result.first.configs.last.default?
        assert_same false, result.first.configs.last.read_only?
        assert_same false, result.first.configs.last.sensitive?
        assert_same false, result.first.configs.last.synonym?
        refute_empty result.first.configs.last.synonyms
        assert_same true, result.first.configs.last.synonyms.last.synonym?
      end
    end

    context "when we want to describe non-existing topic" do
      let(:resources) { [described_class::Resource.new(type: :topic, name: SecureRandom.uuid)] }

      it "expect to raise error" do
        error = assert_raises(Rdkafka::RdkafkaError) { result }
        assert_match(/unknown_topic_or_part/, error.message)
      end
    end

    context "when trying to describe existing and non-existing resources" do
      before { Karafka::Admin.create_topic(topic_name, 2, 1) }

      let(:resources) do
        [
          described_class::Resource.new(type: :topic, name: topic_name),
          described_class::Resource.new(type: :topic, name: SecureRandom.uuid)
        ]
      end

      it "expect to raise error" do
        error = assert_raises(Rdkafka::RdkafkaError) { result }
        assert_match(/unknown_topic_or_part/, error.message)
      end
    end

    context "when we want to describe a consumer group" do
      let(:group_id) { SecureRandom.uuid }
      let(:resources) { [described_class::Resource.new(type: :group, name: group_id)] }
      let(:session_timeout) do
        result.first.configs.find { |config| config.name == "consumer.session.timeout.ms" }
      end

      it do
        assert_equal 1, result.size
        assert_equal :group, result.first.type
        assert_equal group_id, result.first.name
        assert_equal "45000", session_timeout.value
        assert_same true, session_timeout.default?
      end
    end

    context "when trying to query multiple brokers at the same time" do
      let(:resources) do
        [
          described_class::Resource.new(type: :broker, name: "1"),
          described_class::Resource.new(type: :broker, name: "2")
        ]
      end

      it "expect to raise error" do
        error = assert_raises(Rdkafka::RdkafkaError) { result }
        assert_match(/conflict/, error.message)
      end
    end

    context "when a resource name has a null byte" do
      let(:instance) { described_class.new }
      let(:null_resource) do
        described_class::Resource.new(type: :group, name: "#{SecureRandom.uuid}\0x")
      end
      let(:admin_waits) { [] }

      before do
        instance
        described_class.stubs(:new).returns(instance)
        instance.stubs(:with_admin_wait).with { |*args| admin_waits << args }
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.describe(null_resource)
        end

        assert_empty admin_waits
      end
    end

    context "when the same topic resource is given more than once" do
      let(:instance) { described_class.new }
      let(:admin_waits) { [] }

      before do
        instance
        described_class.stubs(:new).returns(instance)
        instance.stubs(:with_admin_wait).with { |*args| admin_waits << args }
      end

      it "expect to raise without calling Kafka and name the resource" do
        resource = described_class::Resource.new(type: :topic, name: topic_name)

        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.describe(resource, resource)
        end

        # The message is the errors hash inspect, so the name's quotes come out escaped
        assert_match(/topic \\"#{topic_name}\\" given more than once/, error.message)
        assert_empty admin_waits
      end
    end

    context "when the same broker resource is given more than once, not adjacent" do
      let(:instance) { described_class.new }
      let(:admin_waits) { [] }

      before do
        instance
        described_class.stubs(:new).returns(instance)
        instance.stubs(:with_admin_wait).with { |*args| admin_waits << args }
      end

      it "expect to raise without calling Kafka and name the resource" do
        broker = described_class::Resource.new(type: :broker, name: "1")
        other = described_class::Resource.new(type: :topic, name: topic_name)

        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.describe(broker, other, broker)
        end

        assert_match(/broker \\"1\\" given more than once/, error.message)
        assert_empty admin_waits
      end
    end

    context "when a name has a null byte and a resource is also duplicated" do
      let(:instance) { described_class.new }
      let(:admin_waits) { [] }

      before do
        instance
        described_class.stubs(:new).returns(instance)
        instance.stubs(:with_admin_wait).with { |*args| admin_waits << args }
      end

      it "expect the null-byte name error, not the duplicate error" do
        dup = described_class::Resource.new(type: :topic, name: topic_name)
        bad = described_class::Resource.new(type: :topic, name: "#{SecureRandom.uuid}\0x")

        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.describe(dup, dup, bad)
        end

        assert_includes error.message, "null bytes"
        refute_includes error.message, "given more than once"
        assert_empty admin_waits
      end
    end
  end

  describe "#alter" do
    let(:result) do
      result = described_class.alter(*resources)
      # We add 100 ms to make sure that Kafka has time to apply change
      sleep(0.1)
      result
    end

    let(:described_config) do
      lambda do
        Karafka::Admin::Configs.describe(resources).first.configs.find do |config|
          config.name == config_name
        end.value
      end
    end

    # Altering a config is applied asynchronously by the broker. On a fresh or slow CI broker the
    # new value is not always visible on the immediately following describe, so both a
    # precondition established via `alter` in a `before` block and the outcome of the tested
    # `alter` can still read as the old value. Poll (bounded) until the config reflects the
    # expected value so the test observes a deterministic state.
    def wait_for_config(reader, expected)
      50.times do
        return if reader.call == expected

        sleep(0.1)
      end

      # Fail loudly instead of proceeding with an unmet precondition, which would otherwise surface
      # later as a confusing value mismatch that points at the wrong cause.
      raise "Expected config to become #{expected.inspect} but it stayed #{reader.call.inspect}"
    end

    before { Karafka::Admin.create_topic(topic_name, 2, 1) }

    context "when there is nothing to alter in a resource" do
      let(:resources) { [described_class::Resource.new(type: :broker, name: "1")] }

      it { assert_equal 1, result.size }
    end

    context "when we want to set a valid value on a topic" do
      let(:config_name) { "delete.retention.ms" }
      let(:config_value) { rand(86_400_001..86_800_000).to_s }
      let(:resources) { [described_class::Resource.new(type: :topic, name: topic_name)] }

      before { resources.first.set(config_name, config_value) }

      it do
        assert_equal "86400000", described_config.call
        result
        wait_for_config(described_config, config_value)
        assert_equal config_value, described_config.call
      end
    end

    context "when we want to set an invalid value on a topic" do
      let(:config_name) { "delete.retention.ms" }
      let(:config_value) { "-100" }
      let(:resources) { [described_class::Resource.new(type: :topic, name: topic_name)] }

      before { resources.first.set(config_name, config_value) }

      it do
        error = assert_raises(Rdkafka::RdkafkaError) { result }
        assert_match(/invalid_config/, error.message)
      end
    end

    context "when we want to delete a predefined value on a topic" do
      let(:config_name) { "delete.retention.ms" }
      let(:config_value) { nil }
      let(:resources) { [described_class::Resource.new(type: :topic, name: topic_name)] }

      before do
        setter = described_class::Resource.new(type: :topic, name: topic_name)
        setter.set(config_name, 100_000)
        described_class.alter(setter)
        wait_for_config(described_config, "100000")

        resources.first.delete(config_name)
      end

      it "expect to reset to cluster default" do
        assert_equal "100000", described_config.call
        result
        wait_for_config(described_config, "86400000")
        assert_equal "86400000", described_config.call
      end
    end

    context "when we want to append to a topic" do
      let(:config_name) { "cleanup.policy" }
      let(:config_value) { "compact" }
      let(:resources) { [described_class::Resource.new(type: :topic, name: topic_name)] }

      before do
        setter = described_class::Resource.new(type: :topic, name: topic_name)
        setter.set(config_name, "delete")
        described_class.alter(setter)
        wait_for_config(described_config, "delete")

        resources.first.append(config_name, config_value)
      end

      it "expect to append to the previous" do
        assert_equal "delete", described_config.call
        result
        wait_for_config(described_config, "delete,compact")
        assert_equal "delete,compact", described_config.call
      end
    end

    context "when we want to both delete and set multiple settings" do
      let(:resources) { [described_class::Resource.new(type: :topic, name: topic_name)] }

      before do
        resources.first.set("cleanup.policy", "compact")
        resources.first.delete("delete.retention.ms")
      end

      it { result }
    end

    context "when we want to operate on few resources" do
      let(:resources) do
        [
          described_class::Resource.new(type: :topic, name: topic_name),
          described_class::Resource.new(type: :topic, name: "#{topic_name}2")
        ]
      end

      before do
        Karafka::Admin.create_topic("#{topic_name}2", 2, 1)
        resources.first.set("cleanup.policy", "compact")
        resources.last.delete("delete.retention.ms")
      end

      it { result }
    end

    context "when we want to subtract from a topic" do
      let(:config_name) { "cleanup.policy" }
      let(:config_value) { "compact" }
      let(:resources) { [described_class::Resource.new(type: :topic, name: topic_name)] }

      before do
        setter = described_class::Resource.new(type: :topic, name: topic_name)
        setter.set(config_name, "delete,compact")
        described_class.alter(setter)
        wait_for_config(described_config, "delete,compact")

        resources.first.delete(config_name, config_value)
      end

      it "expect to delete from the config value" do
        assert_equal "delete,compact", described_config.call
        result
        wait_for_config(described_config, "delete")
        assert_equal "delete", described_config.call
      end
    end

    context "when we want to set a valid value on a consumer group" do
      let(:config_name) { "consumer.heartbeat.interval.ms" }
      let(:resources) { [described_class::Resource.new(type: :group, name: SecureRandom.uuid)] }

      before { resources.first.set(config_name, 6_000) }

      it do
        assert_equal "5000", described_config.call
        result
        wait_for_config(described_config, "6000")
        assert_equal "6000", described_config.call
      end
    end

    context "when we want to set an invalid value on a consumer group" do
      let(:resources) { [described_class::Resource.new(type: :group, name: SecureRandom.uuid)] }

      before { resources.first.set("consumer.session.timeout.ms", 1) }

      it "expect to reject the value" do
        error = assert_raises(Rdkafka::RdkafkaError) { result }
        assert_match(/group\.consumer\.min\.session\.timeout\.ms/, error.message)
      end
    end

    context "when we only validate a valid value on a consumer group" do
      let(:config_name) { "consumer.heartbeat.interval.ms" }
      let(:resources) { [described_class::Resource.new(type: :group, name: SecureRandom.uuid)] }

      before { resources.first.set(config_name, 6_000) }

      it "expect not to change it" do
        assert_equal "5000", described_config.call
        described_class.alter(*resources, validate_only: true)
        sleep(0.1)
        assert_equal "5000", described_config.call
      end
    end

    context "when we only validate an out of bounds value on a consumer group" do
      let(:resources) { [described_class::Resource.new(type: :group, name: SecureRandom.uuid)] }

      before { resources.first.set("consumer.session.timeout.ms", 1) }

      it "expect to reject the value" do
        error = assert_raises(Rdkafka::RdkafkaError) do
          described_class.alter(*resources, validate_only: true)
        end

        assert_match(/group\.consumer\.min\.session\.timeout\.ms/, error.message)
      end
    end

    context "when we want to set a valid value on a broker" do
      let(:config_name) { "background.threads" }
      let(:broker_name) { "1" }
      let(:config_value) { (threads_before.to_i + 1).to_s }
      let(:resources) { [described_class::Resource.new(type: :broker, name: broker_name)] }
      let(:threads_before) { described_config.call }

      before do
        resources.first.set(config_name, config_value)
        threads_before
      end

      it "expect to be able to alter broker settings" do
        assert_equal threads_before.to_s, described_config.call
        result
        wait_for_config(described_config, (threads_before.to_i + 1).to_s)
        assert_equal (threads_before.to_i + 1).to_s, described_config.call
      end
    end

    context "when a resource name has a null byte" do
      let(:instance) { described_class.new }
      let(:null_resource) do
        described_class::Resource.new(type: :group, name: "#{SecureRandom.uuid}\0x")
      end
      let(:admin_waits) { [] }

      before do
        instance
        described_class.stubs(:new).returns(instance)
        instance.stubs(:with_admin_wait).with { |*args| admin_waits << args }
      end

      it "expect to raise without calling Kafka" do
        null_resource.set("retention.ms", "1000")

        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.alter(null_resource)
        end

        assert_empty admin_waits
      end
    end

    context "when the same topic resource is given more than once" do
      let(:instance) { described_class.new }
      let(:admin_waits) { [] }

      before do
        instance
        described_class.stubs(:new).returns(instance)
        instance.stubs(:with_admin_wait).with { |*args| admin_waits << args }
      end

      it "expect to raise without calling Kafka and name the resource" do
        first = described_class::Resource.new(type: :topic, name: topic_name)
        second = described_class::Resource.new(type: :topic, name: topic_name)
        first.set("retention.ms", "1000")
        second.set("cleanup.policy", "compact")

        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.alter(first, second)
        end

        # The message is the errors hash inspect, so the name's quotes come out escaped
        assert_match(/topic \\"#{topic_name}\\" given more than once/, error.message)
        assert_empty admin_waits
      end
    end

    context "when the same broker resource is given more than once, not adjacent" do
      let(:instance) { described_class.new }
      let(:admin_waits) { [] }

      before do
        instance
        described_class.stubs(:new).returns(instance)
        instance.stubs(:with_admin_wait).with { |*args| admin_waits << args }
      end

      it "expect to raise without calling Kafka and name the resource" do
        broker = described_class::Resource.new(type: :broker, name: "1")
        other = described_class::Resource.new(type: :topic, name: topic_name)
        broker.set("background.threads", "12")

        error = assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.alter(broker, other, broker)
        end

        assert_match(/broker \\"1\\" given more than once/, error.message)
        assert_empty admin_waits
      end
    end
  end
end
