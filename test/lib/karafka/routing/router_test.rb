# frozen_string_literal: true

describe_current do
  let(:router) { described_class }

  before do
    Karafka::App.config.internal.routing.builder.clear

    Karafka::App.config.internal.routing.builder.draw do
      topic :topic_name1 do
        consumer Class.new(Karafka::BaseConsumer)
      end
    end
  end

  describe ".find_by" do
    context "when we look for non existing topic by name" do
      let(:topic_name) { rand.to_s }
      let(:expected_error) { Karafka::Errors::NonMatchingRouteError }

      it { assert_nil router.find_by(name: topic_name) }
    end

    context "when we look for existing topic" do
      let(:topic) { Karafka::App.config.internal.routing.builder.last.topics.last }
      let(:topic_name) { topic.name }

      it { assert_equal topic, router.find_by(name: topic_name) }
    end
  end

  describe ".find_or_initialize_by_name" do
    let(:found_topic) { router.find_or_initialize_by_name(topic_name) }

    context "when we look for non existing topic" do
      let(:topic_name) { rand.to_s }

      it "expect to create it with group reference" do
        refute_nil found_topic.group
      end

      it "expect to match the name" do
        assert_equal topic_name, found_topic.name
      end
    end

    context "when we look for existing topic" do
      let(:topic) { Karafka::App.config.internal.routing.builder.last.topics.last }
      let(:topic_name) { topic.name }

      it { assert_equal topic, router.find_by(name: topic_name) }
    end
  end
end
