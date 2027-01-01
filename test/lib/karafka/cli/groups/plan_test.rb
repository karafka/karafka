# frozen_string_literal: true

describe_current do
  let(:plan) { described_class.new(delete_undeclared: delete_undeclared) }
  let(:delete_undeclared) { false }
  let(:printed) { [] }
  let(:validations) { [] }
  let(:group_configs) { [] }

  let(:described) do
    resource = Karafka::Admin::Configs::Resource.new(type: :group, name: "orders_app")
    group_configs.each { |config| resource.configs << config }
    [resource]
  end

  def config(name, value, source)
    Karafka::Admin::Configs::Config.new(name: name, value: value, source: source)
  end

  before do
    lines = printed
    plan.stubs(:puts).with { |text = ""| lines << text.to_s }

    calls = validations
    Karafka::Admin::Configs.stubs(:describe).returns(described)
    Karafka::Admin::Configs.stubs(:alter).with { |*args| calls << args }
  end

  describe "#call" do
    context "when no groups are declared" do
      it "does not describe anything and returns false" do
        Karafka::Admin::Configs.expects(:describe).never

        assert_same false, plan.call
        assert(printed.any? { |line| line.include?("No declarative consumer groups or share groups exist") })
      end
    end

    context "when a declared config is not set on the group" do
      let(:group_configs) { [config("consumer.session.timeout.ms", "45000", :default_config)] }

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end
      end

      it "prints it as added and returns true" do
        assert_same true, plan.call
        assert(printed.any? { |line| line.include?("consumer group orders_app") })
        assert(printed.any? { |line| line.include?("+") && line.match?(/consumer\.session\.timeout\.ms.*45000.*60000/) })
      end

      it "validates the change without applying it" do
        plan.call

        assert_equal 1, validations.size
        resource, options = validations.first
        assert_equal({ validate_only: true }, options)
        assert_equal(
          [{ name: "consumer.session.timeout.ms", value: "60000", op_type: 0 }],
          resource.to_native_hash[:configs]
        )
      end
    end

    context "when a declared value equals the default but is not set on the group" do
      let(:group_configs) { [config("consumer.session.timeout.ms", "45000", :default_config)] }

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 45_000
        end
      end

      it "sets it on the group" do
        assert_same true, plan.call
        assert(printed.any? { |line| line.include?("+") && line.include?("consumer.session.timeout.ms") })
      end
    end

    context "when a declared config is set on the group with the same value" do
      let(:group_configs) { [config("consumer.session.timeout.ms", "60000", :group_config)] }

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end
      end

      it "reports no changes and does not validate" do
        assert_same false, plan.call
        assert(printed.any? { |line| line.include?("No changes needed") })
        assert_empty validations
      end
    end

    context "when a declared config is set on the group with another value" do
      let(:group_configs) { [config("consumer.session.timeout.ms", "50000", :group_config)] }

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end
      end

      it "prints it as changed and returns true" do
        assert_same true, plan.call
        assert(printed.any? { |line| line.include?("~") && line.include?("consumer.session.timeout.ms") })
        assert(printed.any? { |line| line.match?(/50000.*60000/) })
      end
    end

    context "when a config set on the group is not declared" do
      let(:group_configs) do
        [
          config("consumer.assignment.interval.ms", "1000", :default_config),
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
        assert_same false, plan.call
        refute(printed.any? { |line| line.include?("consumer.heartbeat.interval.ms") })
      end

      context "when deleting undeclared configs" do
        let(:delete_undeclared) { true }

        it "prints it as deleted and validates the deletion" do
          assert_same true, plan.call
          assert(printed.any? { |line| line.include?("-") && line.match?(/consumer\.heartbeat\.interval\.ms.*6000/) })
          assert_equal(
            [{ name: "consumer.heartbeat.interval.ms", value: "", op_type: 1 }],
            validations.first.first.to_native_hash[:configs]
          )
        end
      end
    end

    context "when a share group is declared" do
      let(:described) do
        resource = Karafka::Admin::Configs::Resource.new(type: :group, name: "jobs")
        resource.configs << config("share.record.lock.duration.ms", "30000", :default_config)
        [resource]
      end

      before do
        Karafka::App.declaratives.share_group(:jobs) do
          config "share.record.lock.duration.ms" => 60_000
        end
      end

      it "names the share group" do
        assert_same true, plan.call
        assert(printed.any? { |line| line.include?("share group jobs") })
      end
    end

    context "when a group belongs to another cluster" do
      before do
        Karafka::App
          .declaratives
          .consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }
          .bootstrap_servers = "other:9092"
      end

      it "skips it" do
        Karafka::Admin::Configs.expects(:describe).never

        assert_same false, plan.call
      end
    end

    context "when the broker would not accept a change" do
      let(:group_configs) { [config("consumer.session.timeout.ms", "45000", :default_config)] }

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 1
        end

        Karafka::Admin::Configs.stubs(:alter).raises(Rdkafka::RdkafkaError.new(40))

        configs = stub.responds_like_instance_of(Karafka::Admin::Configs)
        configs.stubs(:alter).raises(Rdkafka::RdkafkaError.new(40))
        Karafka::Admin::Configs.stubs(:new).returns(configs)
      end

      it "prints the group as invalid and raises" do
        assert_raises(Karafka::Errors::CommandValidationError) { plan.call }
        assert(printed.any? { |line| line.include?("configuration is invalid") })
      end
    end

    context "when validating a change fails for another reason" do
      let(:group_configs) { [config("consumer.session.timeout.ms", "45000", :default_config)] }

      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end

        Karafka::Admin::Configs.stubs(:alter).raises(Rdkafka::RdkafkaError.new(30))
      end

      it "prints the failure and raises" do
        assert_raises(Karafka::Errors::CommandValidationError) { plan.call }
        assert(printed.any? { |line| line.include?("Validating consumer groups and share groups configuration") })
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

      it "validates all of them in one request" do
        assert_same true, plan.call
        assert_equal 1, validations.size
        assert_equal %w[orders_app jobs], validations.first[0..-2].map(&:name)
        assert_equal({ validate_only: true }, validations.first.last)
      end

      context "when the cluster returns them in another order" do
        before do
          described.first.configs.replace([config("consumer.session.timeout.ms", "60000", :group_config)])
          Karafka::Admin::Configs.stubs(:describe).returns(described.reverse)
        end

        it "compares each group with its own configs" do
          assert_same true, plan.call
          assert(printed.any? { |line| line.include?("consumer group jobs") })
          refute(printed.any? { |line| line.include?("consumer group orders_app") })
        end
      end

      context "when the broker would not accept a change of one of them" do
        let(:group_validations) { [] }
        let(:group_error) { Rdkafka::RdkafkaError.new(40) }

        before do
          Karafka::Admin::Configs.stubs(:alter).raises(Rdkafka::RdkafkaError.new(40))

          calls = group_validations
          configs = stub.responds_like_instance_of(Karafka::Admin::Configs)
          configs.stubs(:alter).with { |*args| calls << args }.returns([]).then.raises(group_error)

          Karafka::Admin::Configs
            .expects(:new)
            .once
            .with { |options| options[:external_client].wrapped.is_a?(Rdkafka::Admin) }
            .returns(configs)
        end

        it "validates each group on its own over one admin client without applying anything" do
          assert_raises(Karafka::Errors::CommandValidationError) { plan.call }
          assert_equal %w[orders_app jobs], group_validations.map { |args| args.first.name }
          assert_equal [{ validate_only: true }] * 2, group_validations.map(&:last)
        end

        context "when validating one of them fails for another reason" do
          let(:group_error) { Rdkafka::RdkafkaError.new(30) }

          it "prints the failure with the group and raises" do
            assert_raises(Karafka::Errors::CommandValidationError) { plan.call }
            assert(printed.any? { |line| line.include?("Validating consumer group jobs configuration") })
            refute(printed.any? { |line| line.include?("configuration is invalid") })
          end
        end

        it "names only that group as invalid and raises" do
          assert_raises(Karafka::Errors::CommandValidationError) { plan.call }
          assert(printed.any? { |line| line.include?("consumer group jobs") && line.include?("!") })
          refute(printed.any? { |line| line.include?("consumer group orders_app") && line.include?("!") })
        end
      end
    end

    context "when the cluster is older than Kafka 4.0" do
      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end

        Karafka::Admin::Configs.stubs(:describe).raises(Rdkafka::RdkafkaError.new(42))
      end

      it "names the Kafka version requirement and raises" do
        assert_raises(Karafka::Errors::CommandValidationError) { plan.call }
        assert(printed.any? { |line| line.include?("group configs need Kafka 4.0+") })
      end
    end

    context "when describing the groups fails for another reason" do
      before do
        Karafka::App.declaratives.consumer_group(:orders_app) do
          config "consumer.session.timeout.ms" => 60_000
        end

        Karafka::Admin::Configs.stubs(:describe).raises(Rdkafka::RdkafkaError.new(30))
      end

      it "prints the failure and raises" do
        assert_raises(Karafka::Errors::CommandValidationError) { plan.call }
        assert(printed.any? { |line| line.include?("Describing consumer groups and share groups configuration") })
        refute(printed.any? { |line| line.include?("Kafka 4.0+") })
      end
    end
  end
end
