# frozen_string_literal: true

describe_current do
  let(:topics_configs) { described_class.new(topic_name) }
  let(:topic_name) { generate_topic_name }

  before { Karafka::Admin.create_topic(topic_name, 1, 1) }

  describe "#names" do
    it do
      assert_includes topics_configs.names, "retention.ms"
      assert_includes topics_configs.names, "cleanup.policy"
    end

    it { refute_includes topics_configs.names, "log.retention.bytes" }
  end

  describe "#names_with_synonyms" do
    it do
      assert_includes topics_configs.names_with_synonyms, "retention.ms"
      assert_includes topics_configs.names_with_synonyms, "cleanup.policy"
    end

    it { assert_includes topics_configs.names_with_synonyms, "log.retention.bytes" }
  end
end
