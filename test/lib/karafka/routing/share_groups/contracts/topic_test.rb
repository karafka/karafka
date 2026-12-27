# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      id: "id",
      name: "name",
      active: true,
      consumer: Class.new(Karafka::ShareConsumer),
      deserializers: {},
      kafka: { "bootstrap.servers": "localhost:9092" },
      max_messages: 10,
      max_wait_time: 10_000,
      subscription_group_details: {
        name: SecureRandom.hex(6)
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when we validate name" do
    context "when it has an invalid second line" do
      before { config[:name] = "ok\nbad name!" }

      it { refute_predicate check, :success? }
    end

    context "when it is a dot" do
      before { config[:name] = "." }

      it { refute_predicate check, :success? }
    end

    context "when it is longer than 249 characters" do
      before { config[:name] = "a" * 250 }

      it { refute_predicate check, :success? }
    end
  end

  context "when we validate consumer" do
    context "when topic is not active" do
      before do
        config[:consumer] = nil
        config[:active] = false
      end

      it "expect not to require consumer" do
        assert_predicate check, :success?
      end
    end

    context "when it is a by-name String reference" do
      before { config[:consumer] = "SomeConsumerByName" }

      it { assert_predicate check, :success? }
    end

    context "when it is a share consumer instance" do
      before { config[:consumer] = Class.new(Karafka::ShareConsumer).new }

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

  context "when we validate bootstrap servers" do
    context "when they are missing" do
      before { config[:kafka] = { "message.max.bytes" => 1_000 } }

      it { refute_predicate check, :success? }
      it { assert_equal %i[kafka.bootstrap.servers], check.errors.keys }
    end

    context "when they are nil" do
      before { config[:kafka] = { "bootstrap.servers": nil } }

      it { refute_predicate check, :success? }
      it { assert_equal %i[kafka.bootstrap.servers], check.errors.keys }
    end

    context "when they are an empty string" do
      before { config[:kafka] = { "bootstrap.servers": "" } }

      it { refute_predicate check, :success? }
      it { assert_equal %i[kafka.bootstrap.servers], check.errors.keys }
    end

    context "when they are not a string" do
      before { config[:kafka] = { "bootstrap.servers": %w[localhost:9092] } }

      it { refute_predicate check, :success? }
      it { assert_equal %i[kafka.bootstrap.servers], check.errors.keys }
    end
  end
end
