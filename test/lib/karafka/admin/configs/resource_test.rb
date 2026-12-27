# frozen_string_literal: true

describe_current do
  let(:resource) { described_class.new(type: type, name: resource_name) }

  let(:type) { :topic }
  let(:resource_name) { "test_topic" }

  describe "#initialize" do
    context "with valid parameters" do
      it "initializes a resource with the correct type and name" do
        assert_equal type, resource.type
        assert_equal resource_name, resource.name
      end
    end

    context "with a group type" do
      let(:type) { :group }
      let(:resource_name) { "test_group" }

      it { assert_equal :group, resource.type }

      it "maps to the librdkafka group resource type" do
        assert_equal(
          Rdkafka::Bindings::RD_KAFKA_RESOURCE_GROUP,
          resource.to_native_hash[:resource_type]
        )
      end
    end

    context "with a group type as an integer" do
      let(:type) { Rdkafka::Bindings::RD_KAFKA_RESOURCE_GROUP }

      it { assert_equal :group, resource.type }
    end

    context "with an unknown type" do
      let(:type) { :unknown }

      it "raises a KeyError" do
        assert_raises(KeyError) { resource }
      end
    end
  end

  describe "operation methods" do
    let(:config_name) { "test_config" }
    let(:config_value) { "test_value" }
    let(:operations) { resource.instance_variable_get(:@operations) }

    %i[set delete append subtract].each do |operation_type|
      describe "##{operation_type}" do
        let(:operation) { resource.public_send(operation_type, config_name, config_value) }

        it "adds a config to the #{operation_type} operations list" do
          operation

          refute_empty operations.values.flatten
          assert_equal config_name, operations.values.flatten.first.name
          assert_equal config_value, operations.values.flatten.first.value
        end
      end
    end
  end

  describe "#to_native_hash" do
    let(:native_hash) { resource.to_native_hash }

    before do
      resource.set("set_config", "set_value")
      resource.delete("delete_config")
      resource.append("append_config", "append_value")
      resource.subtract("subtract_config", "subtract_value")
    end

    it "returns a hash suitable for rdkafka with correct operations and config values" do
      assert_equal 2, native_hash[:resource_type]
      assert_equal resource_name, native_hash[:resource_name]
      assert_equal 4, native_hash[:configs].length
      assert_includes native_hash[:configs], { name: "set_config", value: "set_value", op_type: 0 }
      assert_includes native_hash[:configs], { name: "delete_config", value: "", op_type: 1 }
      assert_includes(
        native_hash[:configs],
        { name: "append_config", value: "append_value", op_type: 2 }
      )
      assert_includes(
        native_hash[:configs],
        { name: "subtract_config", value: "subtract_value", op_type: 3 }
      )
    end
  end
end
