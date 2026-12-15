# frozen_string_literal: true

describe_current do
  let(:unknown) do
    Karafka::Admin.with_admin do |admin|
      described_class.new(admin).unknown(topic, configs)
    end
  end

  let(:topic) { Karafka::Declaratives::Topic.new(topic_name) }
  let(:topic_name) { generate_topic_name }
  let(:topics_names) { Karafka::Admin.cluster_info.topics.map { |topic| topic[:topic_name] } }

  context "when the cluster knows all the configs names" do
    let(:configs) { { "retention.ms" => "1", "cleanup.policy" => "compact" } }

    it { assert_equal [], unknown }

    it "expect not to create the topic" do
      unknown

      refute_includes topics_names, topic_name
    end
  end

  context "when the cluster does not know some configs names" do
    let(:configs) { { "retention.msx" => "1", "retention.ms" => "1", "cleanup.policyx" => "x" } }

    it { assert_equal %w[retention.msx cleanup.policyx], unknown }

    it "expect not to create the topic" do
      unknown

      refute_includes topics_names, topic_name
    end
  end

  context "when a config name is a synonym" do
    let(:configs) { { "log.retention.bytes" => "1" } }

    it { assert_equal %w[log.retention.bytes], unknown }
  end

  context "when a known config has an invalid value" do
    let(:configs) { { "retention.ms" => "invalid", "retention.msx" => "1" } }

    it { assert_equal %w[retention.msx], unknown }
  end

  context "when the replication factor is higher than the number of brokers" do
    before { topic.replication_factor = 100 }

    context "when the cluster does not know a config name" do
      let(:configs) { { "retention.msx" => "1" } }

      it { assert_equal %w[retention.msx], unknown }
    end

    context "when the cluster knows all the configs names" do
      let(:configs) { { "retention.ms" => "1" } }

      it do
        error = assert_raises(Rdkafka::RdkafkaError) { unknown }

        assert_match(/replication/, error.message)
      end
    end
  end

  context "when the validation fails for a different reason" do
    let(:configs) { { "retention.msx" => "1" } }

    before { Karafka::Admin.create_topic(topic_name, 1, 1) }

    it do
      error = assert_raises(Rdkafka::RdkafkaError) { unknown }

      assert_match(/topic_already_exists/, error.message)
    end
  end
end
