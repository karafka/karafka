# frozen_string_literal: true

describe_current do
  let(:builder) { described_class.new }

  before { builder.clear }

  after { builder.clear }

  describe "#draw" do
    context "when we use simple topic style" do
      let(:topic1) { builder.first.topics.first }
      let(:topic2) { builder.last.topics.last }
      let(:draw1) do
        builder.draw do
          topic :topic_name1 do
            # Here we should have instance doubles, etc but it takes
            # shitload of time to setup instance evaluation from instance variables,
            # so instead we check against constant names
            consumer Class.new(Karafka::BaseConsumer)
            deserializer ->(data) { data }
          end
        end
      end
      let(:draw2) do
        builder.draw do
          topic :topic_name2 do
            consumer Class.new(Karafka::BaseConsumer)
            deserializer ->(data) { data }
          end
        end
      end

      before do
        draw1
        draw2
      end

      # This needs to have twice same name as for a non grouped in consumer group topics,
      # we build id based on the consumer group id, here it is virtual and built with 'app' as a
      # group name
      it { assert_equal "app_topic_name1", topic1.id }
      it { assert_equal "app_topic_name2", topic2.id }
      it { assert_equal 1, builder.size }
      it { refute_nil topic1.subscription_group_details }
      it { assert_equal "topic_name1", topic1.name }
      it { assert_equal "topic_name2", topic2.name }
      it { refute_nil topic2.subscription_group_details }
      it { assert_equal "app", builder.first.id }
    end

    context "when we use simple topic style with one subscription group and one topic" do
      let(:topic) { builder.first.topics.first }
      let(:draw) do
        builder.draw do
          subscription_group "test" do
            topic :topic_name1 do
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end
        end
      end

      before { draw }

      it { assert_equal({ name: "test" }, topic.subscription_group_details) }
    end

    context "when we use simple topic style with one nameless subscription group" do
      let(:topic) { builder.first.topics.first }

      before do
        builder.draw do
          subscription_group do
            topic :topic_name1 do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end
        end
      end

      it { assert_kind_of String, topic.subscription_group_details[:name] }
      it { refute_empty topic.subscription_group_details[:name] }
    end

    context "when we use simple topic style with a subscription group with keyword arguments" do
      let(:draw) do
        builder.draw do
          subscription_group :test, kafka: { "bootstrap.servers": "localhost:9092" } do
            topic :topic_name1 do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end
        end
      end

      it do
        error = assert_raises(ArgumentError) { draw }
        assert_equal "no keywords accepted", error.message
      end
    end

    context "when we use simple topic style with a nameless subscription group with keyword arguments" do
      let(:draw) do
        builder.draw do
          subscription_group kafka: { "bootstrap.servers": "localhost:9092" } do
            topic :topic_name1 do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end
        end
      end

      it do
        error = assert_raises(ArgumentError) { draw }
        assert_equal "no keywords accepted", error.message
      end
    end

    context "when we use simple topic style with one subscription group and two topics" do
      let(:topic1) { builder.first.topics.first }
      let(:topic2) { builder.first.topics.last }
      let(:draw) do
        builder.draw do
          subscription_group "test" do
            topic :topic_name1 do
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end

            topic :topic_name2 do
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end
        end
      end

      before { draw }

      it { assert_equal({ name: "test" }, topic1.subscription_group_details) }
      it { assert_equal({ name: "test" }, topic2.subscription_group_details) }
    end

    context "when we use simple topic style with many subscription groups" do
      let(:topic1) { builder.first.topics.first }
      let(:topic2) { builder.first.topics.last }
      let(:draw) do
        builder.draw do
          subscription_group "test1" do
            topic :topic_name1 do
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end

          subscription_group "test2" do
            topic :topic_name2 do
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end
        end
      end

      before { draw }

      it { assert_equal({ name: "test1" }, topic1.subscription_group_details) }
      it { assert_equal({ name: "test2" }, topic2.subscription_group_details) }
    end

    context "when we mix subscription group definitions styles" do
      let(:topic1) { builder.first.topics.first }
      let(:topic2) { builder.first.topics.last }
      let(:draw) do
        builder.draw do
          subscription_group "test1" do
            topic :topic_name1 do
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end

          topic :topic_name2 do
            consumer Class.new(Karafka::BaseConsumer)
            deserializer ->(data) { data }
          end
        end
      end

      before { draw }

      it { assert_equal({ name: "test1" }, topic1.subscription_group_details) }
      it { refute_nil topic2.subscription_group_details }
    end

    context "when topics without a subscription group surround subscription group blocks" do
      let(:consumer_class) { Class.new(Karafka::BaseConsumer) }
      let(:groups) do
        builder.first.subscription_groups.map { |sg| sg.topics.map(&:name) }
      end

      context "when there is one subscription group block in between" do
        before do
          consumer = consumer_class

          builder.draw do
            topic(:a) { consumer consumer }
            subscription_group(:s) { topic(:b) { consumer consumer } }
            topic(:c) { consumer consumer }
          end
        end

        it { assert_equal [%w[a c], %w[b]], groups }
      end

      context "when there are multiple subscription group blocks in between" do
        before do
          consumer = consumer_class

          builder.draw do
            topic(:a) { consumer consumer }
            subscription_group(:s1) { topic(:b) { consumer consumer } }
            topic(:c) { consumer consumer }
            subscription_group { topic(:d) { consumer consumer } }
            topic(:e) { consumer consumer }
          end
        end

        it { assert_equal [%w[a c e], %w[b], %w[d]], groups }
      end

      context "when subscription group blocks are nested" do
        before do
          consumer = consumer_class

          builder.draw do
            topic(:a) { consumer consumer }

            subscription_group(:outer) do
              topic(:b) { consumer consumer }
              subscription_group(:inner) { topic(:c) { consumer consumer } }
              topic(:d) { consumer consumer }
            end

            topic(:e) { consumer consumer }
          end
        end

        it { assert_equal [%w[a e], %w[b d], %w[c]], groups }
      end

      context "when a subscription group block is named like the default subscription group" do
        before do
          consumer = consumer_class

          builder.draw do
            topic(:a) { consumer consumer }
          end

          default_name = builder.first.topics.first.subscription_group_details[:name]

          builder.draw do
            subscription_group(default_name) { topic(:b) { consumer consumer } }
            topic(:c) { consumer consumer }
          end
        end

        it { assert_equal [%w[a b c]], groups }
      end

      context "when this happens inside of an explicit consumer group" do
        before do
          consumer = consumer_class

          builder.draw do
            consumer_group(:cg) do
              topic(:a) { consumer consumer }
              subscription_group(:s) { topic(:b) { consumer consumer } }
              topic(:c) { consumer consumer }
            end
          end
        end

        it { assert_equal [%w[a c], %w[b]], groups }
      end

      context "when this happens inside of a share group" do
        let(:groups) do
          builder.share_groups.first.subscription_groups.map { |sg| sg.topics.map(&:name) }
        end

        before do
          consumer = Class.new(Karafka::ShareConsumer)

          builder.draw do
            share_group(:sh) do
              topic(:a) { consumer consumer }
              subscription_group(:s) { topic(:b) { consumer consumer } }
              topic(:c) { consumer consumer }
            end
          end
        end

        it { assert_equal [%w[a c], %w[b]], groups }
      end
    end

    context "when we use 0.6 simple topic style single topic groups" do
      let(:topic1) { builder.first.topics.first }
      let(:topic2) { builder.last.topics.first }
      let(:consumer_group1) do
        builder.draw do
          consumer_group :group_name1 do
            topic :topic_name1 do
              kafka("bootstrap.servers": "localhost:9092")
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end
        end
      end
      let(:consumer_group2) do
        builder.draw do
          consumer_group :group_name2 do
            topic :topic_name2 do
              kafka("bootstrap.servers": "localhost:9093")
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end
        end
      end

      before do
        consumer_group1
        consumer_group2
      end

      it { assert_equal "group_name1_topic_name1", topic1.id }
      it { refute_nil topic1.subscription_group_details }
      it { assert_equal "group_name2_topic_name2", topic2.id }
      it { refute_nil topic2.subscription_group_details }
      it { assert_equal 2, builder.size }
    end

    context "when we use 0.6 simple topic style multiple topic group" do
      let(:topic1) { builder.first.topics.first }
      let(:topic2) { builder.first.topics.last }

      before do
        builder.draw do
          consumer_group :group_name1 do
            topic :topic_name1 do
              kafka("bootstrap.servers": "localhost:9092")
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end

            topic :topic_name2 do
              kafka("bootstrap.servers": "localhost:9092")
              consumer Class.new(Karafka::BaseConsumer)
              deserializer ->(data) { data }
            end
          end
        end
      end

      it { assert_equal "group_name1_topic_name1", topic1.id }
      it { assert_equal "group_name1_topic_name2", topic2.id }
      it { assert_equal 1, builder.size }
    end

    context "when we define multiple consumer groups with multiple subscription groups" do
      let(:topic1) { builder.first.topics.first }
      let(:topic2) { builder.last.topics.last }

      before do
        builder.draw do
          consumer_group :group_name1 do
            subscription_group "test1" do
              topic :topic_name1 do
                kafka("bootstrap.servers": "localhost:9092")
                consumer Class.new(Karafka::BaseConsumer)
                deserializer ->(data) { data }
              end
            end
          end

          consumer_group :group_name2 do
            subscription_group "test2" do
              topic :topic_name2 do
                kafka("bootstrap.servers": "localhost:9092")
                consumer Class.new(Karafka::BaseConsumer)
                deserializer ->(data) { data }
              end
            end
          end
        end
      end

      it { assert_equal "group_name1_topic_name1", topic1.id }
      it { assert_equal "group_name2_topic_name2", topic2.id }
      it { assert_equal 2, builder.size }
    end

    context "when we define invalid route" do
      let(:invalid_route) do
        builder.draw do
          consumer_group "$%^&*(" do
            topic :topic_name1 do
              deserializer ->(data) { data }
            end
          end
        end
      end

      it { assert_raises(Karafka::Errors::InvalidConfigurationError) { invalid_route } }
    end

    context "when we define multiple consumer groups and one is without topics" do
      let(:drawing) do
        builder.draw do
          consumer_group :group_name1 do
            topic(:topic_name1) { consumer Class.new(Karafka::BaseConsumer) }
          end

          consumer_group(:group_name2) { nil }
        end
      end

      it { assert_raises(Karafka::Errors::InvalidConfigurationError) { drawing } }
    end

    context "when a consumer group topic is given a share consumer" do
      let(:drawing) do
        sclass = Class.new(Karafka::ShareConsumer)

        builder.draw do
          consumer_group :group_name1 do
            topic(:topic_name1) { consumer sclass }
          end
        end
      end

      it "expect to be rejected with a clear error" do
        error = assert_raises(Karafka::Errors::InvalidConfigurationError) { drawing }
        assert_match(/consumer group consumer inheriting from Karafka::BaseConsumer/, error.message)
      end
    end
  end

  describe "#redraw" do
    let(:topic1) { builder.first.topics.first }
    let(:topic2) { builder.last.topics.last }
    let(:draw1) do
      builder.draw do
        topic :topic_name1 do
          # Here we should have instance doubles, etc but it takes
          # shitload of time to setup instance evaluation from instance variables,
          # so instead we check against constant names
          consumer Class.new(Karafka::BaseConsumer)
          deserializer ->(data) { data }
        end
      end
    end
    let(:draw2) do
      builder.redraw do
        topic :topic_name2 do
          consumer Class.new(Karafka::BaseConsumer)
          deserializer ->(data) { data }
        end
      end
    end

    before do
      draw1
      draw2
    end

    it { assert_equal "app_topic_name2", topic1.id }
    it { assert_equal 1, builder.size }
    it { assert_equal "topic_name2", topic1.name }
    it { refute_nil topic1.subscription_group_details }
    it { assert_equal "app", builder.first.id }
  end

  describe "#active" do
    let(:active_group) do
      stub(active?: true).responds_like_instance_of(Karafka::Routing::ConsumerGroup)
    end
    let(:inactive_group) do
      stub(active?: false).responds_like_instance_of(Karafka::Routing::ConsumerGroup)
    end

    before do
      builder << active_group
      builder << inactive_group
    end

    it "expect to select only active consumer groups" do
      assert_equal [active_group], builder.active
    end
  end

  describe "#consumer_groups and #share_groups" do
    let(:consumer_class) { Class.new(Karafka::BaseConsumer) }
    let(:share_consumer_class) { Class.new(Karafka::ShareConsumer) }

    before do
      cclass = consumer_class
      sclass = share_consumer_class

      builder.draw do
        consumer_group "cg" do
          topic(:a) { consumer cclass }
        end

        share_group "sg" do
          topic(:b) { consumer sclass }
        end
      end
    end

    after { builder.clear }

    it "expect #consumer_groups to return only consumer groups" do
      assert_equal %w[cg], builder.consumer_groups.map(&:name)
      builder.consumer_groups.each { |group| assert_predicate group, :consumer_group? }
    end

    it "expect #share_groups to return only share groups" do
      assert_equal %w[sg], builder.share_groups.map(&:name)
      builder.share_groups.each { |group| assert_predicate group, :share_group? }
    end

    it "expect the chained views to be reachable via App.routes" do
      assert_respond_to Karafka::App.routes, :consumer_groups
      assert_respond_to Karafka::App.routes, :share_groups
    end
  end
end
