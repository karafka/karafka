# frozen_string_literal: true

describe_current do
  let(:config_name) { "test_config" }
  let(:config_value) { "test_value" }
  let(:default) { -1 }
  let(:read_only) { -1 }
  let(:sensitive) { -1 }
  let(:synonym) { -1 }
  let(:synonyms) { [] }
  let(:source) { :unknown_config }
  let(:config) do
    described_class.new(
      name: config_name,
      value: config_value,
      default: default,
      read_only: read_only,
      sensitive: sensitive,
      synonym: synonym,
      source: source,
      synonyms: synonyms
    )
  end

  describe "#initialize" do
    let(:initialized_config) { config }

    context "with minimum input" do
      let(:default) { 0 }
      let(:read_only) { 0 }
      let(:sensitive) { 0 }
      let(:synonym) { 0 }

      it "initializes correctly with name and value" do
        assert_equal config_name, initialized_config.name
        assert_equal config_value, initialized_config.value
      end
    end

    context "when additional attributes are provided" do
      let(:default) { 1 }
      let(:read_only) { 1 }
      let(:sensitive) { 1 }
      let(:synonym) { 1 }

      it "initializes correctly with all attributes" do
        assert_same true, initialized_config.default?
        assert_same true, initialized_config.read_only?
        assert_same true, initialized_config.sensitive?
        assert_same true, initialized_config.synonym?
      end
    end
  end

  describe "#default?" do
    let(:is_default) { config.default? }

    context "when config is default" do
      let(:default) { 1 }

      it { assert_same true, is_default }
    end

    context "when config is not default" do
      let(:default) { 0 }

      it { assert_same false, is_default }
    end
  end

  describe "#source" do
    let(:config_source) { config.source }

    context "when source is not provided" do
      let(:config) { described_class.new(name: config_name, value: config_value) }

      it { assert_equal :unknown_config, config_source }
    end

    context "when source is provided" do
      let(:source) { :dynamic_topic_config }

      it { assert_equal :dynamic_topic_config, config_source }
    end
  end

  describe "#read_only?" do
    let(:is_read_only) { config.read_only? }

    context "when config is read only" do
      let(:read_only) { 1 }

      it { assert_same true, is_read_only }
    end

    context "when config is not read only" do
      let(:read_only) { 0 }

      it { assert_same false, is_read_only }
    end
  end

  describe "#sensitive?" do
    let(:is_sensitive) { config.sensitive? }

    context "when config is sensitive" do
      let(:sensitive) { 1 }

      it { assert_same true, is_sensitive }
    end

    context "when config is not sensitive" do
      let(:sensitive) { 0 }

      it { assert_same false, is_sensitive }
    end
  end

  describe "#synonym?" do
    let(:is_synonym) { config.synonym? }

    context "when config is a synonym" do
      let(:synonym) { 1 }

      it { assert_same true, is_synonym }
    end

    context "when config is not a synonym" do
      let(:synonym) { 0 }

      it { assert_same false, is_synonym }
    end
  end

  describe ".from_rd_kafka" do
    let(:synonym_config) do
      stub(
        name: "test_synonym",
        value: "synonym_value",
        read_only: 1,
        default: 1,
        sensitive: 1,
        synonym: 1,
        source: Rdkafka::Bindings::RD_KAFKA_CONFIG_SOURCE_DEFAULT_CONFIG,
        synonyms: []
      ).responds_like_instance_of(Rdkafka::Admin::ConfigBindingResult)
    end

    let(:rd_kafka_config) do
      stub(
        name: config_name,
        value: config_value,
        read_only: 1,
        default: 1,
        sensitive: 1,
        synonym: 1,
        source: Rdkafka::Bindings::RD_KAFKA_CONFIG_SOURCE_DYNAMIC_TOPIC_CONFIG,
        synonyms: [synonym_config]
      ).responds_like_instance_of(Rdkafka::Admin::ConfigBindingResult)
    end

    let(:config_from_rd_kafka) { described_class.from_rd_kafka(rd_kafka_config) }

    it "creates a config with synonyms correctly" do
      assert_equal config_name, config_from_rd_kafka.name
      assert_equal config_value, config_from_rd_kafka.value
      assert_equal "test_synonym", config_from_rd_kafka.synonyms.first.name
      assert_equal "synonym_value", config_from_rd_kafka.synonyms.first.value
    end

    it "maps the source codes to symbols" do
      assert_equal :dynamic_topic_config, config_from_rd_kafka.source
      assert_equal :default_config, config_from_rd_kafka.synonyms.first.source
    end

    {
      RD_KAFKA_CONFIG_SOURCE_UNKNOWN_CONFIG: :unknown_config,
      RD_KAFKA_CONFIG_SOURCE_DYNAMIC_TOPIC_CONFIG: :dynamic_topic_config,
      RD_KAFKA_CONFIG_SOURCE_DYNAMIC_BROKER_CONFIG: :dynamic_broker_config,
      RD_KAFKA_CONFIG_SOURCE_DYNAMIC_DEFAULT_BROKER_CONFIG: :dynamic_default_broker_config,
      RD_KAFKA_CONFIG_SOURCE_STATIC_BROKER_CONFIG: :static_broker_config,
      RD_KAFKA_CONFIG_SOURCE_DEFAULT_CONFIG: :default_config,
      RD_KAFKA_CONFIG_SOURCE_GROUP_CONFIG: :group_config
    }.each do |constant, expected_source|
      context "when the source code is #{constant}" do
        let(:rd_kafka_config) do
          stub(
            name: config_name,
            value: config_value,
            read_only: 0,
            default: 0,
            sensitive: 0,
            synonym: 0,
            source: Rdkafka::Bindings.const_get(constant),
            synonyms: []
          ).responds_like_instance_of(Rdkafka::Admin::ConfigBindingResult)
        end

        it { assert_equal expected_source, config_from_rd_kafka.source }
      end
    end

    context "when the source code is not known" do
      let(:rd_kafka_config) do
        stub(
          name: config_name,
          value: config_value,
          read_only: 0,
          default: 0,
          sensitive: 0,
          synonym: 0,
          source: 999,
          synonyms: []
        ).responds_like_instance_of(Rdkafka::Admin::ConfigBindingResult)
      end

      it { assert_equal :unknown_config, config_from_rd_kafka.source }
    end
  end

  describe "#to_native_hash" do
    let(:native_hash) { config.to_native_hash }

    it "returns a hash with name and value" do
      assert_equal config_name, native_hash[:name]
      assert_equal config_value, native_hash[:value]
    end
  end
end
