# frozen_string_literal: true

describe_current do
  let(:align) { described_class.new(delete_undeclared: delete_undeclared) }
  let(:delete_undeclared) { false }
  let(:printed) { [] }
  let(:alterations) { [] }
  let(:group_configs) { [config("consumer.session.timeout.ms", "45000", :default_config)] }

  let(:described) do
    resource = Karafka::Admin::Configs::Resource.new(type: :group, name: "orders_app")
    group_configs.each { |config| resource.configs << config }
    [resource]
  end

  def config(name, value, source)
    Karafka::Admin::Configs::Config.new(name: name, value: value, source: source)
  end

  # @return [Array<Array>] configs of the alterations applied for real
  def applied
    alterations
      .reject { |args| args.last.is_a?(Hash) }
      .map { |resources| resources.map { |resource| resource.to_native_hash[:configs] } }
  end

  before do
    lines = printed
    align.stubs(:puts).with { |text = ""| lines << text.to_s }

    calls = alterations
    Karafka::Admin::Configs.stubs(:describe).returns(described)
    Karafka::Admin::Configs.stubs(:alter).with { |*args| calls << args }
  end

  describe "#call" do
    context "when no groups are declared" do
      it "skips and returns false" do
        Karafka::Admin::Configs.expects(:describe).never

        assert_same false, align.call
        assert(printed.any? { |line| line.include?("no declarative consumer groups or share groups exist") })
      end
    end

    context "when a declared config differs" do
      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end
      end

      it "validates, then applies it and returns true" do
        assert_same true, align.call
        assert_equal 2, alterations.size
        assert_equal({ validate_only: true }, alterations.first.last)
        assert_equal(
          [[[{ name: "consumer.session.timeout.ms", value: "60000", op_type: 0 }]]],
          applied
        )
        assert(printed.any? { |line| line.include?("Updated") && line.include?("consumer group orders_app") })
      end
    end

    context "when declared configs are already set" do
      let(:group_configs) { [config("consumer.session.timeout.ms", "60000", :group_config)] }

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end
      end

      it "skips and returns false" do
        assert_same false, align.call
        assert_empty alterations
        assert(printed.any? { |line| line.include?("no configurations to align") })
      end
    end

    context "when a config set on the group is not declared" do
      let(:group_configs) do
        [
          config("consumer.heartbeat.interval.ms", "6000", :group_config),
          config("consumer.session.timeout.ms", "60000", :group_config)
        ]
      end

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end
      end

      it "keeps it" do
        assert_same false, align.call
        assert_empty alterations
      end

      context "when deleting undeclared configs" do
        let(:delete_undeclared) { true }

        it "deletes it" do
          assert_same true, align.call
          assert_equal(
            [[[{ name: "consumer.heartbeat.interval.ms", value: "", op_type: 1 }]]],
            applied
          )
        end
      end
    end

    context "when the broker would not accept a change of one group" do
      let(:described) do
        %w[orders_app jobs].map do |name|
          resource = Karafka::Admin::Configs::Resource.new(type: :group, name: name)
          resource.configs << config("consumer.session.timeout.ms", "45000", :default_config)
          resource
        end
      end

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end

        Karafka::App.declaratives.consumer_group(:jobs) do
          config "consumer.session.timeout.ms" => 1
        end

        calls = alterations
        Karafka::Admin::Configs
          .stubs(:alter)
          .with { |*args| calls << args }
          .raises(Rdkafka::RdkafkaError.new(40))

        configs = stub.responds_like_instance_of(Karafka::Admin::Configs)
        configs
          .stubs(:alter)
          .with { |*args| calls << args }
          .returns([])
          .then
          .raises(Rdkafka::RdkafkaError.new(40))
        Karafka::Admin::Configs.stubs(:new).returns(configs)
      end

      it "names it, applies nothing and raises" do
        assert_raises(Karafka::Errors::CommandValidationError) { align.call }
        assert_empty applied
        assert(printed.any? { |line| line.include?("consumer group jobs has invalid configuration") && line.include?("invalid_config") })
        refute(printed.any? { |line| line.include?("Updated") })
      end
    end

    context "when many groups have changes" do
      let(:described) do
        %w[orders_app jobs].map do |name|
          resource = Karafka::Admin::Configs::Resource.new(type: :group, name: name)
          resource.configs << config("consumer.session.timeout.ms", "45000", :default_config)
          resource
        end
      end

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end

        Karafka::App.declaratives.consumer_group(:jobs) do
          config "consumer.session.timeout.ms" => 50_000
        end
      end

      it "validates and applies all of them in one request each" do
        assert_same true, align.call
        assert_equal 2, alterations.size
        assert_equal({ validate_only: true }, alterations.first.last)
        assert_equal %w[orders_app jobs], alterations.last.map(&:name)
        assert(printed.any? { |line| line.include?("Updated") && line.include?("consumer group jobs") })
        assert(printed.any? { |line| line.include?("Updated") && line.include?("consumer group orders_app") })
      end
    end

    context "when applying a change fails" do
      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end

        Karafka::Admin::Configs.stubs(:alter).with { |*args| args.size == 2 }.returns([])
        Karafka::Admin::Configs
          .stubs(:alter)
          .with { |*args| args.size == 1 }
          .raises(Rdkafka::RdkafkaError.new(30))
      end

      it "prints the failure and raises" do
        assert_raises(Karafka::Errors::CommandValidationError) { align.call }
        assert(printed.any? { |line| line.include?("Updating consumer groups and share groups configuration") && line.include?("failed") })
      end
    end

    context "when the cluster is older than Kafka 4.0" do
      before do
        Karafka::App.declaratives.share_group(:jobs) do
          config "share.record.lock.duration.ms" => 60_000
        end

        Karafka::Admin::Configs.stubs(:describe).raises(Rdkafka::RdkafkaError.new(42))
      end

      it "names the Kafka version requirement, applies nothing and raises" do
        assert_raises(Karafka::Errors::CommandValidationError) { align.call }
        assert_empty alterations
        assert(printed.any? { |line| line.include?("group configs need Kafka 4.0+") })
      end
    end
  end
end
