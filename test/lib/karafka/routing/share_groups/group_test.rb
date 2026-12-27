# frozen_string_literal: true

describe_current do
  let(:builder) { Karafka::Routing::Builder.new }

  after { builder.clear }

  let(:share_group) { builder.first }
  # Share topics require a share consumer; this spec draws share groups almost everywhere, so the
  # default consumer class is a share consumer and consumer-group draws use `cg_consumer_class`.
  let(:consumer_class) { Class.new(Karafka::ShareConsumer) }
  let(:cg_consumer_class) { Class.new(Karafka::BaseConsumer) }

  context "when drawing a share group" do
    before do
      cclass = consumer_class

      builder.draw do
        share_group "webhooks" do
          topic :events do
            consumer cclass
          end
        end
      end
    end

    it "expect to build a share group" do
      assert_kind_of described_class, share_group
      assert_equal "webhooks", share_group.name
      assert_equal "webhooks", share_group.id
    end

    it "expect the share group to report the share group type" do
      assert_equal :share, share_group.group_type
      assert_predicate share_group, :share_group?
      refute_predicate share_group, :consumer_group?
    end

    it "expect its topics to be share topics carrying the share group type" do
      topic = share_group.topics.first

      assert_kind_of Karafka::Routing::ShareGroups::Topic, topic
      refute_kind_of Karafka::Routing::Topic, topic
      assert_equal :share, topic.group_type
    end

    it "expect App-like helpers to differentiate it from consumer groups" do
      assert_equal [share_group], builder.select(&:share_group?)
      assert_empty builder.select(&:consumer_group?)
    end
  end

  context "when share topics do not inherit consumer-group feature DSL" do
    let(:consumer_topic) { builder.find(&:consumer_group?).topics.first }
    let(:share_topic) { builder.find(&:share_group?).topics.first }

    before do
      cclass = cg_consumer_class
      sclass = consumer_class

      builder.draw do
        consumer_group "cg" do
          topic(:a) { consumer cclass }
        end

        share_group "sg" do
          topic(:b) { consumer sclass }
        end
      end
    end

    # Consumer-group-only routing features are prepended onto the consumer topic only and do not
    # leak onto the share topic. Features share groups also need (pausing, deserializers) are
    # duplicated under `Features::ShareGroups::*` and are covered separately.
    %i[declaratives config].each do |feature|
      it "expect a consumer topic to respond to :#{feature} and a share topic not to" do
        assert_respond_to consumer_topic, feature
        refute_respond_to share_topic, feature
      end
    end

    # The share-group dead letter queue is a Pro feature
    it "expect a consumer topic to have a dead letter queue and a share topic not to" do
      assert_kind_of(
        Karafka::Routing::Features::ConsumerGroups::DeadLetterQueue::Config,
        consumer_topic.dead_letter_queue
      )
      refute_respond_to share_topic, :dead_letter_queue
    end

    # Pausing is provided for both modes in the same format (a per-mode `Pausing::Config` and a
    # `#pause` reader on each topic class), so share topics carry it just like consumer topics.
    it "expect both consumer and share topics to expose pausing" do
      assert_respond_to consumer_topic, :pause
      assert_respond_to share_topic, :pause
      assert_kind_of Karafka::Routing::Features::ShareGroups::Pausing::Config, share_topic.pause
    end

    # `active` is not an on/off switch here: it marks whether the settings were set explicitly for
    # this topic (`true`) or inherited from the global defaults (`false`). There is no per-topic
    # override path yet, so the inherited case is the only reachable one and is what we pin.
    it "expect the share topic pause config to be marked as inherited" do
      assert_same false, share_topic.pause.active?
    end

    it "expect the share topic to_h to be frozen" do
      assert_predicate share_topic.to_h, :frozen?
    end

    # Deserializers are provided for both modes in the same format (a per-mode feature prepended
    # onto each topic class), since share groups also process message payloads, keys and headers.
    it "expect both consumer and share topics to expose active deserializers" do
      assert_respond_to consumer_topic, :deserializers
      assert_respond_to share_topic, :deserializers
      assert_predicate share_topic.deserializers, :active?
    end

    it "expect the share topic to_h to include pause and deserializers" do
      assert_includes consumer_topic.to_h, :deserializers
      assert_includes consumer_topic.to_h, :pause
      assert_includes share_topic.to_h, :deserializers
      assert_includes share_topic.to_h, :pause
    end
  end

  context "when routing defaults use consumer-group-only calls" do
    # Groups read the defaults from the global routing builder, so this context draws on it
    let(:builder) { Karafka::App.routes }

    let(:consumer_topic) { builder.find(&:consumer_group?).topics.first }
    let(:share_topic) { builder.find(&:share_group?).topics.first }
    let(:payload_deserializer) { ->(message) { message.raw_payload } }

    before do
      cclass = cg_consumer_class
      sclass = consumer_class
      deserializer = payload_deserializer

      builder.draw do
        defaults do
          config(partitions: 2)
          dead_letter_queue(topic: "dlq", independent: true)
          deserializers(payload: deserializer)
        end

        consumer_group "cg" do
          topic(:a) { consumer cclass }
        end

        share_group "sg" do
          topic(:b) { consumer sclass }
        end
      end
    end

    it "expect consumer topics to get the defaults" do
      assert_equal 2, consumer_topic.declaratives.partitions
      assert_equal "dlq", consumer_topic.dead_letter_queue.topic
      assert_same true, consumer_topic.dead_letter_queue.independent
      assert_equal payload_deserializer, consumer_topic.deserializers.payload
    end

    it "expect share topics not to get any of the defaults" do
      refute_includes share_topic.to_h, :declaratives
      refute_includes share_topic.to_h, :dead_letter_queue
      assert_kind_of Karafka::Deserializers::Payload, share_topic.deserializers.payload
    end
  end

  context "when the global pause settings are customized" do
    let(:share_topic) { builder.find(&:share_group?).topics.first }
    let(:original_timeout) { Karafka::App.config.pause.timeout }
    let(:original_max_timeout) { Karafka::App.config.pause.max_timeout }
    let(:original_backoff) { Karafka::App.config.pause.with_exponential_backoff }

    # The pause config is built lazily and memoized the first time it is read, which happens while
    # the routes are drawn - so the global values have to be in place before `draw`. Distinct
    # values matter too: the suite pins timeout and max_timeout to the same number, so comparing
    # against the live config would pass even if the two reads were swapped.
    before do
      original_timeout
      original_max_timeout
      original_backoff

      Karafka::App.config.pause.timeout = 1_234
      Karafka::App.config.pause.max_timeout = 5_678
      Karafka::App.config.pause.with_exponential_backoff = true

      cclass = consumer_class

      builder.draw do
        share_group "sg" do
          topic(:b) { consumer cclass }
        end
      end
    end

    after do
      Karafka::App.config.pause.timeout = original_timeout
      Karafka::App.config.pause.max_timeout = original_max_timeout
      Karafka::App.config.pause.with_exponential_backoff = original_backoff
    end

    it "expect the share topic to inherit each global pause setting" do
      assert_equal 1_234, share_topic.pause.timeout
      assert_equal 5_678, share_topic.pause.max_timeout
      assert_same true, share_topic.pause.with_exponential_backoff
    end
  end

  context "with backwards-compatible flat aliases" do
    it "expect Routing::ConsumerGroup to alias ConsumerGroups::Group" do
      assert_same Karafka::Routing::ConsumerGroups::Group, Karafka::Routing::ConsumerGroup
    end

    it "expect Routing::Topic to alias ConsumerGroups::Topic" do
      assert_same Karafka::Routing::ConsumerGroups::Topic, Karafka::Routing::Topic
    end
  end

  context "when a share group and a consumer group are drawn together" do
    it "expect both to validate and coexist" do
      cclass = cg_consumer_class
      sclass = consumer_class

      builder.draw do
        consumer_group "orders" do
          topic(:orders) { consumer cclass }
        end

        share_group "webhooks" do
          topic(:webhooks) { consumer sclass }
        end
      end

      assert_equal %i[consumer share], builder.map(&:group_type).sort
    end
  end

  context "when regexp-style topic definitions are used in a share group" do
    it "expect a Regexp topic reference to be rejected by the topic contract with a clear error" do
      cclass = consumer_class

      error = assert_raises(Karafka::Errors::InvalidConfigurationError) do
        builder.draw do
          share_group "sg" do
            topic(/events.*/) { consumer cclass }
          end
        end
      end

      assert_match(/regexp\/pattern topic subscriptions are not supported for share groups/, error.message)
    end

    it "expect a librdkafka-style '^' pattern string to be rejected with a clear error" do
      cclass = consumer_class

      error = assert_raises(Karafka::Errors::InvalidConfigurationError) do
        builder.draw do
          share_group "sg" do
            topic("^events-.*") { consumer cclass }
          end
        end
      end

      assert_match(/not supported for share groups/, error.message)
    end
  end

  context "when the topic consumer is not a share consumer" do
    it "expect a consumer-group consumer to be rejected with a clear error" do
      cclass = cg_consumer_class

      error = assert_raises(Karafka::Errors::InvalidConfigurationError) do
        builder.draw do
          share_group "sg" do
            topic(:events) { consumer cclass }
          end
        end
      end

      assert_match(/share consumer inheriting from Karafka::ShareConsumer/, error.message)
    end

    it "expect a share consumer to be accepted" do
      sclass = consumer_class

      builder.draw do
        share_group "sg" do
          topic(:events) { consumer sclass }
        end
      end
    end

    it "expect a by-name (String/Symbol) consumer reference to be tolerated" do
      builder.draw do
        share_group "sg1" do
          topic(:events) { consumer "SomeShareConsumerByName" }
        end
      end

      builder.draw do
        share_group "sg2" do
          topic(:events) { consumer :SomeShareConsumerByName }
        end
      end
    end
  end
end
