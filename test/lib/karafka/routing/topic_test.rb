# frozen_string_literal: true

describe_current do
  let(:topic) { described_class.new(topic_name, group) }

  let(:group) { stub(id: group_id).responds_like_instance_of(Karafka::Routing::ConsumerGroup) }
  let(:topic_name) { "test" }
  let(:group_id) { rand.to_s }
  let(:consumer) { Class.new(Karafka::BaseConsumer) }

  before { topic.consumer = consumer }

  describe "#name" do
    it "expect to return stringified topic" do
      assert_equal topic_name.to_s, topic.name
    end
  end

  describe "#group" do
    it { assert_equal group, topic.group }
  end

  describe "#consumer_group" do
    # Backwards-compatible alias of `#group`. Kept to protect the public API.
    it { assert_equal group, topic.consumer_group }
    it { assert_same topic.group, topic.consumer_group }
  end

  describe "#id" do
    it { assert_equal "#{group.id}_#{topic_name}", topic.id }
  end

  describe "#consumer_class" do
    # This is just an alias
    it { assert_equal topic.consumer_class, topic.consumer }
  end

  describe "#consumer" do
    # A named consumer class that we can redefine under the same constant to simulate a code
    # reload (Zeitwerk swaps the constant to a fresh class object with the same name)
    let(:original_consumer) { Class.new(Karafka::BaseConsumer) }
    let(:reloaded_consumer) { Class.new(Karafka::BaseConsumer) }

    after do
      Object.class_eval { remove_const(:ReloadableConsumer) } if Object.const_defined?(:ReloadableConsumer, false)
    end

    # Replaces an earlier value the way a code reload does; `after` removes the constant
    def stub_const(name, value)
      Object.class_eval { remove_const(name) } if Object.const_defined?(name, false)
      Object.const_set(name, value)
    end

    context "when persistence is turned on" do
      it { assert_equal topic.consumer_class, topic.consumer }

      context "when the consumer class is redefined under the same name (code reload)" do
        before do
          stub_const("ReloadableConsumer", original_consumer)
          topic.consumer = ReloadableConsumer
          # Simulate a reload: the constant now points at a fresh class
          stub_const("ReloadableConsumer", reloaded_consumer)
        end

        it "expect to keep the originally assigned (cached) class, not re-resolving by name" do
          assert_equal original_consumer, topic.consumer
        end
      end
    end

    context "when persistence is off" do
      before { topic.consumer_persistence = false }

      it { assert_equal topic.consumer_class, topic.consumer }

      context "when given class cannot be found" do
        before { topic.consumer = "Na" }

        it "expect to return the consumer as it is expected to be an anonymous class" do
          assert_equal topic.consumer_class, topic.consumer
        end
      end

      context "when the consumer class is redefined under the same name (code reload)" do
        before do
          stub_const("ReloadableConsumer", original_consumer)
          topic.consumer = ReloadableConsumer
          # Simulate a reload: the constant now points at a fresh class
          stub_const("ReloadableConsumer", reloaded_consumer)
        end

        # This is the code-reload contract: with persistence off we re-fetch the class by name so
        # a reloaded consumer definition is picked up instead of the stale cached class object
        it "expect to re-resolve the class by name and return the reloaded class" do
          assert_equal reloaded_consumer, topic.consumer
          refute_equal original_consumer, topic.consumer
        end
      end
    end
  end

  %w[kafka manual_offset_management max_messages max_wait_time].each do |attribute|
    it { assert_respond_to topic, attribute }
  end

  describe "#kafka=" do
    context "when inherit is set on a frozen hash" do
      let(:settings) { { inherit: true, "client.id": "custom" }.freeze }

      before { topic.kafka = settings }

      it { assert_equal "custom", topic.kafka[:"client.id"] }
      it { assert_equal Karafka::App.config.kafka[:"bootstrap.servers"], topic.kafka[:"bootstrap.servers"] }
      it { refute_includes topic.kafka, :inherit }
    end

    context "when one settings hash is used by two topics" do
      let(:settings) { { inherit: true, "fetch.wait.max.ms": 100 } }
      let(:other_topic) { described_class.new("other", group) }

      before do
        topic.kafka = settings
        other_topic.kafka = settings
      end

      it { assert_equal({ inherit: true, "fetch.wait.max.ms": 100 }, settings) }
      it { assert_equal Karafka::App.config.kafka[:"bootstrap.servers"], other_topic.kafka[:"bootstrap.servers"] }
      it { assert_equal 100, other_topic.kafka[:"fetch.wait.max.ms"] }
    end

    context "when settings without inherit are changed after assignment" do
      let(:settings) { { "bootstrap.servers": "host:9092" } }

      before do
        topic.kafka = settings
        settings[:"client.id"] = "changed"
      end

      it { assert_equal({ "bootstrap.servers": "host:9092" }, topic.kafka) }
    end
  end

  describe "#active?" do
    context "when there are no topics in the topics" do
      it { assert_same true, topic.active? }
    end

    context "when our topic name is in server topics" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:topics, topic_name)
      end

      it { assert_same true, topic.active? }
    end

    context "when our topic name is not in server topics" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:topics, "na")
      end

      it { assert_same false, topic.active? }
    end

    context "when we set the topic to active via #active" do
      before { topic.active(true) }

      it { assert_same true, topic.active? }
    end

    context "when we set the topic to inactive via #active" do
      before { topic.active(false) }

      it { assert_same false, topic.active? }
    end
  end

  describe "#to_h" do
    let(:expected_keys) do
      %i[
        kafka deserializers max_messages max_wait_time initial_offset id name active consumer
        group_id consumer_group_id pause
        subscription_group_details active_job consumer_persistence dead_letter_queue declaratives
        inline_insights manual_offset_management eofed
      ]
    end

    it "expect to contain all the topic attrs plus some inherited" do
      assert_equal expected_keys.sort, topic.to_h.keys.sort
    end
  end
end
