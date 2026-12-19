# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      id: "id",
      name: "name",
      active: true,
      consumer: Class.new(Karafka::BaseConsumer),
      deserializers: {},
      kafka: { "bootstrap.servers": "localhost:9092" },
      max_messages: 10,
      max_wait_time: 10_000,
      initial_offset: "earliest",
      subscription_group_details: {
        name: SecureRandom.hex(6)
      }
    }
  end

  context "when we check for the errors yml file reference" do
    it "expect to have all of them defined" do
      stringified = described_class.config.error_messages.to_s

      described_class.rules.each do |rule|
        assert_includes stringified, rule.path.last.to_s
      end
    end
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when we validate id" do
    context "when it is nil" do
      before { config[:id] = nil }

      it { refute_predicate check, :success? }
    end

    context "when it is not a string" do
      before { config[:id] = 2 }

      it { refute_predicate check, :success? }
    end

    context "when it is an invalid string" do
      before { config[:id] = "%^&*(" }

      it { refute_predicate check, :success? }
    end

    context "when it has an invalid second line" do
      before { config[:id] = "ok\nbad id!" }

      it { refute_predicate check, :success? }
    end
  end

  context "when we validate name" do
    context "when it is nil" do
      before { config[:name] = nil }

      it { refute_predicate check, :success? }
    end

    context "when it is not a string" do
      before { config[:name] = 2 }

      it { refute_predicate check, :success? }
    end

    context "when it is an invalid string" do
      before { config[:name] = "%^&*(" }

      it { refute_predicate check, :success? }
    end

    context "when it has an invalid second line" do
      before { config[:name] = "ok\nbad name!" }

      it { refute_predicate check, :success? }
    end

    context "when it is a dot" do
      before { config[:name] = "." }

      it { refute_predicate check, :success? }
    end

    context "when it is a double dot" do
      before { config[:name] = ".." }

      it { refute_predicate check, :success? }
    end

    context "when it is three dots" do
      before { config[:name] = "..." }

      it { assert_predicate check, :success? }
    end

    context "when it is 249 characters long" do
      before { config[:name] = "a" * 249 }

      it { assert_predicate check, :success? }
    end

    context "when it is longer than 249 characters" do
      before { config[:name] = "a" * 250 }

      it { refute_predicate check, :success? }
    end

    context "when considering namespaces" do
      context "with consistent namespacing style" do
        context "with dot style" do
          before { config[:name] = "yc.auth.cmd.shopper-registrations.1" }

          it { assert_predicate check, :success? }
        end

        context "with underscore style" do
          before { config[:name] = "yc_auth_cmd_shopper-registrations_1" }

          it { assert_predicate check, :success? }
        end
      end

      context "with inconsistent namespacing style" do
        before { config[:name] = "yc.auth.cmd.shopper-registrations_1" }

        it { refute_predicate check, :success? }
      end

      context "when strict_topics_namespacing is set to false" do
        before do
          config[:name] = "yc.auth.cmd.shopper-registrations_1"
          Karafka::App.config.strict_topics_namespacing = false
        end

        after { Karafka::App.config.strict_topics_namespacing = true }

        it { assert_predicate check, :success? }
      end
    end
  end

  context "when we validate subscription_group_details" do
    context "when name is nil" do
      before { config[:subscription_group_details][:name] = nil }

      it { refute_predicate check, :success? }
    end

    context "when name is not a string" do
      before { config[:subscription_group_details][:name] = 2 }

      it { refute_predicate check, :success? }
    end

    context "when it is an empty string" do
      before { config[:subscription_group_details][:name] = "" }

      it { refute_predicate check, :success? }
    end
  end

  context "when validating max_messages" do
    context "when not numeric" do
      before { config[:max_messages] = "100" }

      it { refute_predicate check, :success? }
    end

    context "when zero" do
      before { config[:max_messages] = 0 }

      it { refute_predicate check, :success? }
    end

    context "when missing" do
      before { config.delete(:max_messages) }

      it { refute_predicate check, :success? }
    end
  end

  context "when validating max_wait_time" do
    context "when not numeric" do
      before { config[:max_wait_time] = "100" }

      it { refute_predicate check, :success? }
    end

    context "when zero" do
      before { config[:max_wait_time] = 0 }

      it { refute_predicate check, :success? }
    end

    context "when below the minimum of 10" do
      before { config[:max_wait_time] = 5 }

      it { refute_predicate check, :success? }

      it "states the minimum in the error message" do
        assert_equal "must be an integer bigger or equal to 10", check.errors.to_h[:max_wait_time]
      end
    end

    context "when equal to the minimum of 10" do
      before { config[:max_wait_time] = 10 }

      it { assert_predicate check, :success? }
    end

    context "when missing" do
      before { config.delete(:max_wait_time) }

      it { refute_predicate check, :success? }
    end
  end

  context "when we validate consumer" do
    context "when it is not present" do
      before { config[:consumer] = nil }

      it { refute_predicate check, :success? }
    end

    context "when topic is not active" do
      before do
        config[:consumer] = nil
        config[:active] = false
      end

      it "expect not to require consumer" do
        assert_predicate check, :success?
      end
    end

    context "when it is a consumer group consumer" do
      before { config[:consumer] = Class.new(Karafka::BaseConsumer) }

      it { assert_predicate check, :success? }
    end

    context "when it is a share consumer" do
      before { config[:consumer] = Class.new(Karafka::ShareConsumer) }

      it "expect not to be valid with a share-consumer-required error" do
        refute_predicate check, :success?
        assert_includes check.errors.to_h[:consumer], "consumer group consumer"
      end
    end

    context "when it is not a consumer class at all" do
      before { config[:consumer] = Class.new }

      it { refute_predicate check, :success? }
    end

    context "when it is a by-name String reference" do
      before { config[:consumer] = "SomeConsumerByName" }

      it { assert_predicate check, :success? }
    end

    context "when it is a by-name Symbol reference" do
      before { config[:consumer] = :SomeConsumerByName }

      it { assert_predicate check, :success? }
    end

    context "when it is a consumer instance" do
      before { config[:consumer] = Class.new(Karafka::BaseConsumer).new }

      it "expect not to be valid with a class-required error" do
        refute_predicate check, :success?
        assert_includes check.errors.to_h[:consumer], "consumer class or its name"
      end
    end

    context "when it is an Integer" do
      before { config[:consumer] = 123 }

      it { refute_predicate check, :success? }
    end
  end

  context "when we validate active" do
    context "when it is nil" do
      before { config[:active] = nil }

      it { refute_predicate check, :success? }
    end

    context "when it is not a boolean" do
      before { config[:active] = 2 }

      it { refute_predicate check, :success? }
    end
  end

  context "when we validate deserializers" do
    context "when it is not present" do
      before { config[:deserializers] = nil }

      it { refute_predicate check, :success? }
    end
  end

  context "when kafka contains errors from rdkafka" do
    before { config[:kafka] = { "message.max.bytes" => 0 } }

    it { refute_predicate check, :success? }
  end

  context "when kafka has some stuff but not bootstrap servers" do
    before { config[:kafka] = { "message.max.bytes" => 1_000 } }

    it { refute_predicate check, :success? }
  end

  context "when bootstrap servers are nil" do
    before { config[:kafka] = { "bootstrap.servers": nil } }

    it { refute_predicate check, :success? }
    it { assert_equal %i[kafka.bootstrap.servers], check.errors.keys }
  end

  context "when bootstrap servers are an empty string" do
    before { config[:kafka] = { "bootstrap.servers": "" } }

    it { refute_predicate check, :success? }
    it { assert_equal %i[kafka.bootstrap.servers], check.errors.keys }
  end

  context "when bootstrap servers are not a string" do
    before { config[:kafka] = { "bootstrap.servers": %w[localhost:9092] } }

    it { refute_predicate check, :success? }
  end

  context "when kafka is missing totally" do
    before { config.delete(:kafka) }

    it { refute_predicate check, :success? }
  end

  context "when kafka is not a hash" do
    before { config[:kafka] = rand }

    it { refute_predicate check, :success? }
  end

  context "when we validate initial_offset" do
    context "when it is not present" do
      before { config[:initial_offset] = nil }

      it { refute_predicate check, :success? }
    end

    context "when earliest" do
      before { config[:initial_offset] = "earliest" }

      it { assert_predicate check, :success? }
    end

    context "when latest" do
      before { config[:initial_offset] = "latest" }

      it { assert_predicate check, :success? }
    end

    context "when not supported" do
      before { config[:initial_offset] = rand.to_s }

      it { refute_predicate check, :success? }
    end
  end
end
