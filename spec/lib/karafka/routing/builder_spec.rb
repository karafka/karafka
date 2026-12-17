# frozen_string_literal: true

RSpec.describe_current do
  subject(:builder) { described_class.new }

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
      it { expect(topic1.id).to eq "app_topic_name1" }
      it { expect(topic2.id).to eq "app_topic_name2" }
      it { expect(builder.size).to eq 1 }
      it { expect(topic1.subscription_group_details).not_to be_nil }
      it { expect(topic1.name).to eq "topic_name1" }
      it { expect(topic2.name).to eq "topic_name2" }
      it { expect(topic2.subscription_group_details).not_to be_nil }
      it { expect(builder.first.id).to eq "app" }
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

      it { expect(topic.subscription_group_details).to eq(name: "test") }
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

      it { expect(topic.subscription_group_details[:name]).to be_a(String) }
      it { expect(topic.subscription_group_details[:name]).not_to be_empty }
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

      it { expect { draw }.to raise_error(ArgumentError, "no keywords accepted") }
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

      it { expect { draw }.to raise_error(ArgumentError, "no keywords accepted") }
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

      it { expect(topic1.subscription_group_details).to eq(name: "test") }
      it { expect(topic2.subscription_group_details).to eq(name: "test") }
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

      it { expect(topic1.subscription_group_details).to eq(name: "test1") }
      it { expect(topic2.subscription_group_details).to eq(name: "test2") }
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

      it { expect(topic1.subscription_group_details).to eq(name: "test1") }
      it { expect(topic2.subscription_group_details).not_to be_nil }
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

        it { expect(groups).to eq([%w[a c], %w[b]]) }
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

        it { expect(groups).to eq([%w[a c e], %w[b], %w[d]]) }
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

        it { expect(groups).to eq([%w[a e], %w[b d], %w[c]]) }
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

        it { expect(groups).to eq([%w[a b c]]) }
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

        it { expect(groups).to eq([%w[a c], %w[b]]) }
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

        it { expect(groups).to eq([%w[a c], %w[b]]) }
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

      it { expect(topic1.id).to eq "group_name1_topic_name1" }
      it { expect(topic1.subscription_group_details).not_to be_nil }
      it { expect(topic2.id).to eq "group_name2_topic_name2" }
      it { expect(topic2.subscription_group_details).not_to be_nil }
      it { expect(builder.size).to eq 2 }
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

      it { expect(topic1.id).to eq "group_name1_topic_name1" }
      it { expect(topic2.id).to eq "group_name1_topic_name2" }
      it { expect(builder.size).to eq 1 }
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

      it { expect(topic1.id).to eq "group_name1_topic_name1" }
      it { expect(topic2.id).to eq "group_name2_topic_name2" }
      it { expect(builder.size).to eq 2 }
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

      it { expect { invalid_route }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
    end

    context "when we define multiple consumer groups and one is without topics" do
      subject(:drawing) do
        builder.draw do
          consumer_group :group_name1 do
            topic(:topic_name1) { consumer Class.new(Karafka::BaseConsumer) }
          end

          consumer_group(:group_name2) { nil }
        end
      end

      it { expect { drawing }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
    end

    context "when a consumer group topic is given a share consumer" do
      subject(:drawing) do
        sclass = Class.new(Karafka::ShareConsumer)

        builder.draw do
          consumer_group :group_name1 do
            topic(:topic_name1) { consumer sclass }
          end
        end
      end

      it "expect to be rejected with a clear error" do
        expect { drawing }.to raise_error(
          Karafka::Errors::InvalidConfigurationError,
          /consumer group consumer inheriting from Karafka::BaseConsumer/
        )
      end
    end

    context "when group configs are declared in routing" do
      subject(:drawing) do
        consumer = consumer_class

        builder.draw do
          consumer_group :orders_app do
            group_config "consumer.session.timeout.ms" => 60_000
            group_config "consumer.heartbeat.interval.ms" => 6_000

            topic(:orders) { consumer consumer }
          end
        end
      end

      let(:consumer_class) { Class.new(Karafka::BaseConsumer) }
      let(:groups) { Karafka::App.declaratives.groups }

      it "declares them for the consumer group with the cluster it uses" do
        drawing

        expect(groups.size).to eq(1)
        expect(groups.first.name).to eq("orders_app")
        expect(groups.first.type).to eq(:consumer)
        expect(groups.first.bootstrap_servers).to eq(Karafka::App.config.kafka[:"bootstrap.servers"])
        expect(groups.first.details).to eq(
          "consumer.session.timeout.ms": 60_000,
          "consumer.heartbeat.interval.ms": 6_000
        )
      end

      context "when the same routes are drawn again" do
        before { drawing }

        it "keeps one declaration" do
          builder.redraw do
            consumer_group :orders_app do
              group_config "consumer.session.timeout.ms" => 60_000

              topic(:orders) { consumer Class.new(Karafka::BaseConsumer) }
            end
          end

          expect(groups.size).to eq(1)
        end
      end

      context "when a declaratives draw declares another value" do
        before do
          Karafka::App.declaratives.consumer_group(:orders_app) do
            config "consumer.session.timeout.ms" => 50_000
          end
        end

        it { expect { drawing }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
      end

      context "when routing declares another value for the same config" do
        subject(:drawing) do
          builder.draw do
            consumer_group :orders_app do
              group_config "consumer.session.timeout.ms" => 60_000
              group_config "consumer.session.timeout.ms" => 50_000

              topic(:orders) { consumer Class.new(Karafka::BaseConsumer) }
            end
          end
        end

        it { expect { drawing }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
      end

      context "when a share group config is declared for a consumer group" do
        subject(:drawing) do
          builder.draw do
            consumer_group :orders_app do
              group_config "share.record.lock.duration.ms" => 60_000

              topic(:orders) { consumer Class.new(Karafka::BaseConsumer) }
            end
          end
        end

        it { expect { drawing }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
      end

      context "when topics set their own group.id" do
        subject(:drawing) do
          builder.draw do
            consumer_group :orders_app do
              group_config "consumer.session.timeout.ms" => 60_000

              topic(:orders) do
                consumer Class.new(Karafka::BaseConsumer)
                kafka("group.id": "orders-custom", inherit: true)
              end

              topic(:events) do
                consumer Class.new(Karafka::BaseConsumer)
              end
            end
          end
        end

        it "declares them for each group.id the consumer group uses" do
          drawing

          expect(groups.map(&:name)).to contain_exactly("orders-custom", "orders_app")
          expect(groups.map(&:details).uniq).to eq([{ "consumer.session.timeout.ms": 60_000 }])
        end
      end

      context "when a share group declares them" do
        subject(:drawing) do
          builder.draw do
            share_group :jobs do
              group_config "share.record.lock.duration.ms" => 60_000

              topic(:jobs) { consumer Class.new(Karafka::ShareConsumer) }
            end
          end
        end

        it "declares them for the share group" do
          drawing

          expect(groups.map(&:name)).to eq(["jobs"])
          expect(groups.first.type).to eq(:share)
        end
      end

      context "when subscription groups share the group.id" do
        subject(:drawing) do
          builder.draw do
            consumer_group :orders_app do
              group_config "consumer.session.timeout.ms" => 60_000
              group_config "consumer.heartbeat.interval.ms" => 6_000

              subscription_group :first do
                topic(:orders) { consumer Class.new(Karafka::BaseConsumer) }
              end

              subscription_group :second do
                topic(:events) { consumer Class.new(Karafka::BaseConsumer) }
              end
            end
          end
        end

        it "declares the group once with the configs of all group_config calls" do
          allow(Karafka::App.declaratives).to receive(:bridge_group_configs).and_call_original

          drawing

          expect(Karafka::App.declaratives).to have_received(:bridge_group_configs).once
          expect(groups.first.details.size).to eq(2)
        end
      end

      context "when the routes are redrawn with another value" do
        before { drawing }

        it "replaces the earlier routing declaration" do
          builder.redraw do
            consumer_group :orders_app do
              group_config "consumer.session.timeout.ms" => 50_000

              topic(:orders) { consumer Class.new(Karafka::BaseConsumer) }
            end
          end

          expect(groups.map(&:details)).to eq([{ "consumer.session.timeout.ms": 50_000 }])
        end
      end

      context "when the routes are cleared" do
        before do
          Karafka::App.declaratives.consumer_group(:orders_app) do
            config "consumer.session.timeout.ms" => 60_000
          end

          Karafka::App.declaratives.consumer_group(:standalone)

          drawing
        end

        it "removes the routing declarations and keeps the declaratives draw ones" do
          builder.clear

          expect(groups.map(&:name)).to contain_exactly("orders_app", "standalone")
          expect(groups.find { |group| group.name == "orders_app" }.details).to eq(
            "consumer.session.timeout.ms": 60_000
          )
        end
      end

      context "when the declaratives draw declares the same value after the routes" do
        before do
          drawing

          Karafka::App.declaratives.draw do
            consumer_group :orders_app do
              config "consumer.session.timeout.ms" => 60_000
            end
          end
        end

        let(:expected) { { "consumer.session.timeout.ms": 60_000 } }

        it "keeps the declaratives draw value after the routes are cleared" do
          builder.clear

          expect(groups.map(&:details)).to eq([expected])
          expect(groups.first.bootstrap_servers).to be_nil
        end

        it "keeps the declaratives draw value after a redraw without the group" do
          builder.redraw do
            consumer_group :other_app do
              topic(:other) { consumer Class.new(Karafka::BaseConsumer) }
            end
          end

          expect(groups.map(&:details)).to eq([expected])
          expect(groups.first.bootstrap_servers).to be_nil
        end
      end

      context "when the declared entries are changed after the draw" do
        let(:entries) { { "consumer.session.timeout.ms" => 60_000 } }

        before do
          group_entries = entries

          builder.draw do
            consumer_group :orders_app do
              group_config group_entries

              topic(:orders) { consumer Class.new(Karafka::BaseConsumer) }
            end
          end

          entries["consumer.session.timeout.ms"] = 50_000
        end

        it "does not fail a later draw of other routes" do
          expect do
            builder.draw do
              consumer_group :other_app do
                topic(:other) { consumer Class.new(Karafka::BaseConsumer) }
              end
            end
          end.not_to raise_error
        end
      end

      context "when a consumer group declares no group configs" do
        subject(:drawing) do
          builder.draw do
            consumer_group :orders_app do
              topic(:orders) { consumer Class.new(Karafka::BaseConsumer) }
            end
          end
        end

        it "declares no groups" do
          drawing

          expect(groups).to be_empty
        end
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

    it { expect(topic1.id).to eq "app_topic_name2" }
    it { expect(builder.size).to eq 1 }
    it { expect(topic1.name).to eq "topic_name2" }
    it { expect(topic1.subscription_group_details).not_to be_nil }
    it { expect(builder.first.id).to eq "app" }
  end

  describe "#active" do
    let(:active_group) { instance_double(Karafka::Routing::ConsumerGroup, active?: true) }
    let(:inactive_group) { instance_double(Karafka::Routing::ConsumerGroup, active?: false) }

    before do
      builder << active_group
      builder << inactive_group
    end

    it "expect to select only active consumer groups" do
      expect(builder.active).to eq [active_group]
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
      expect(builder.consumer_groups.map(&:name)).to eq(%w[cg])
      expect(builder.consumer_groups).to all(be_consumer_group)
    end

    it "expect #share_groups to return only share groups" do
      expect(builder.share_groups.map(&:name)).to eq(%w[sg])
      expect(builder.share_groups).to all(be_share_group)
    end

    it "expect the chained views to be reachable via App.routes" do
      expect(Karafka::App.routes).to respond_to(:consumer_groups)
      expect(Karafka::App.routes).to respond_to(:share_groups)
    end
  end
end
