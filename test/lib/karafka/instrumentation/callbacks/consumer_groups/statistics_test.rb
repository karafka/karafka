# frozen_string_literal: true

describe_current do
  let(:callback) do
    described_class.new(subscription_group_id, group_id, client_name)
  end

  let(:subscription_group_id) { SecureRandom.hex(6) }
  let(:group_id) { SecureRandom.hex(6) }
  let(:client_name) { SecureRandom.hex(6) }
  let(:monitor) { Karafka.monitor }

  describe "#call" do
    let(:changed) { [] }
    let(:statistics) { {} }

    before do
      monitor.subscribe("statistics.emitted") do |event|
        changed << event[:statistics]
      end

      callback.call(statistics)
    end

    context "when emitted statistics refer different producer" do
      it "expect not to emit them" do
        assert_empty changed
      end
    end

    context "when emitted statistics refer to expected producer" do
      let(:statistics) { { "name" => client_name } }

      it "expects to emit them" do
        assert_equal [statistics], changed
      end
    end

    context "when we emit more statistics" do
      before do
        5.times do |count|
          callback.call("msg_count" => count, "name" => client_name)
        end
      end

      it { assert_equal 5, changed.size }

      it "expect to decorate them" do
        # First is also decorated but wit no change
        assert_equal 0, changed.first["msg_count_d"]
        assert_equal 1, changed.last["msg_count_d"]
      end
    end
  end

  describe "emitted event data format" do
    let(:events) { [] }
    let(:event) { events.first }
    let(:statistics) { { "name" => client_name, "val" => 1, "str" => 1 } }

    before do
      monitor.subscribe("statistics.emitted") do |event|
        events << event
      end

      callback.call(statistics)
    end

    it { assert_equal "statistics.emitted", event.id }
    it { assert_equal subscription_group_id, event[:subscription_group_id] }
    it { assert_equal group_id, event[:consumer_group_id] }
    it { assert_equal group_id, event[:group_id] }
    it { assert_equal statistics, event[:statistics] }
    it { assert_equal 0, event[:statistics]["val_d"] }
  end

  describe "decorator_class" do
    let(:custom_decorator_class) { Class.new(Karafka::Core::Monitoring::StatisticsDecorator) }

    before do
      Karafka::App.config.internal.statistics.consumer_groups
        .stubs(:decorator_class)
        .returns(custom_decorator_class)
    end

    it "instantiates the decorator configured via config.internal.statistics.consumer_groups.decorator_class" do
      assert_instance_of(
        custom_decorator_class,
        callback.instance_variable_get(:@statistics_decorator)
      )
    end
  end

  describe "behavior on errors" do
    context "when an error occurs in the call" do
      let(:events) { [] }
      let(:event) { events.first }
      let(:statistics) { { "name" => client_name } }

      before do
        monitor.subscribe("statistics.emitted") do
          raise StandardError
        end

        monitor.subscribe("error.occurred") do |event|
          events << event
        end
      end

      it { callback.call(statistics) }

      it "expect to catch it and pipe to the instrumentation errors" do
        callback.call(statistics)

        refute_empty events
        assert_equal "callbacks.statistics.error", events.last[:type]
      end
    end
  end
end
