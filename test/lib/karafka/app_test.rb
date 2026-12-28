# frozen_string_literal: true

describe_current do
  let(:app_class) { described_class }

  describe "#consumer_groups" do
    let(:builder) { described_class.config.internal.routing.builder }

    it "returns consumer_groups builder" do
      assert_equal builder, app_class.consumer_groups
    end
  end

  describe "#share_groups" do
    let(:consumer_class) { Class.new(Karafka::BaseConsumer) }
    let(:share_consumer_class) { Class.new(Karafka::ShareConsumer) }

    after { described_class.consumer_groups.clear }

    it "returns only the defined share groups" do
      cclass = consumer_class
      sclass = share_consumer_class

      described_class.consumer_groups.draw do
        consumer_group("cg") { topic(:a) { consumer cclass } }
        share_group("sg") { topic(:b) { consumer sclass } }
      end

      assert_equal %w[sg], app_class.share_groups.map(&:name)
      assert_predicate app_class.share_groups.first, :share_group?
    end

    it "is empty when no share groups are defined" do
      assert_equal [], app_class.share_groups
    end
  end

  describe "Karafka delegations" do
    %i[
      root
      env
    ].each do |delegation|
      describe "##{delegation}" do
        let(:return_value) { Object.new }
        let(:calls) { [] }

        before { Karafka.stubs(delegation).with { |*args| calls << args }.returns(return_value) }

        it "expect to delegate #{delegation} method to Karafka module" do
          assert_equal return_value, app_class.public_send(delegation)
          assert_equal 1, calls.size
        end
      end
    end
  end

  describe "Karafka::Status delegations" do
    %i[
      run!
      running?
      stop!
      done?
    ].each do |delegation|
      describe "##{delegation}" do
        let(:return_value) { Object.new }
        let(:calls) { [] }

        before do
          described_class
            .config
            .internal
            .status
            .stubs(delegation)
            .with { |*args| calls << args }
            .returns(return_value)
        end

        it "expect to delegate #{delegation} method to Karafka module" do
          assert_equal return_value, app_class.public_send(delegation)

          assert_equal 1, calls.size
        end
      end
    end
  end

  describe "#declaratives" do
    it "returns a Declaratives::Builder" do
      assert_kind_of Karafka::Declaratives::Builder, app_class.declaratives
    end

    it "returns the same builder instance on repeated calls" do
      assert_same app_class.declaratives, app_class.declaratives
    end

    context "with standalone draw DSL" do
      before do
        app_class.declaratives.draw do
          topic :orders do
            partitions 10
            replication_factor 3
            config "retention.ms" => 604_800_000
          end

          topic :events do
            partitions 50
          end
        end
      end

      it "creates topic declarations" do
        topics = app_class.declaratives.topics
        assert_equal 2, topics.size
        names = topics.map(&:name)
        assert_equal %w[events orders], names.sort
      end

      it "stores topic configuration correctly" do
        orders = app_class.declaratives.find_topic(:orders)
        assert_equal 10, orders.partitions
        assert_equal 3, orders.replication_factor
        assert_equal({ "retention.ms": 604_800_000 }, orders.details)
      end
    end

    context "with draw + routes coexistence" do
      before do
        app_class.declaratives.draw do
          topic :standalone_topic do
            partitions 20
          end
        end

        app_class.routes.draw do
          topic :routed_topic do
            consumer Class.new(Karafka::BaseConsumer)
            config(partitions: 5, replication_factor: 2)
          end
        end
      end

      it "both topics are in the repository" do
        standalone = app_class.declaratives.find_topic(:standalone_topic)
        routed = app_class.declaratives.find_topic(:routed_topic)

        refute_nil standalone
        refute_nil routed
        assert_equal 20, standalone.partitions
        assert_equal 5, routed.partitions
      end
    end
  end

  describe "#subscription_groups" do
    context "when no routes are drawn" do
      it { assert_equal({}, app_class.subscription_groups) }
    end
  end

  describe "#assignments" do
    let(:assignments) { rand }

    before do
      Karafka::Instrumentation::AssignmentsTracker.instance.stubs(:current).returns(assignments)
    end

    it "expect to delegate to the assignments tracker" do
      assert_equal assignments, app_class.assignments
    end
  end
end
