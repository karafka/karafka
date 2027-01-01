# frozen_string_literal: true

describe_current do
  let(:callback) do
    described_class.new(
      subscription_group_id,
      group_id,
      client_name
    )
  end

  let(:subscription_group_id) { SecureRandom.hex(6) }
  let(:group_id) { SecureRandom.hex(6) }
  let(:client_name) { SecureRandom.hex(6) }
  let(:monitor) { Karafka.monitor }
  let(:error) { Rdkafka::RdkafkaError.new(1, []) }

  describe "#call" do
    let(:changed) { [] }

    before do
      monitor.subscribe("error.occurred") do |event|
        changed << event[:error]
      end

      callback.call(client_name, error)
    end

    context "when emitted error refer different producer" do
      let(:callback) do
        described_class.new(subscription_group_id, group_id, "other")
      end

      it "expect not to emit them" do
        assert_empty changed
      end
    end

    context "when emitted error refer to expected producer" do
      it "expects to emit them" do
        assert_equal [error], changed
      end
    end
  end

  describe "emitted event data format" do
    let(:changed) { [] }
    let(:event) { changed.first }

    before do
      monitor.subscribe("error.occurred") do |stat|
        changed << stat
      end

      callback.call(client_name, error)
    end

    it { assert_equal "error.occurred", event.id }
    it { assert_equal subscription_group_id, event[:subscription_group_id] }
    it { assert_equal group_id, event[:consumer_group_id] }
    it { assert_equal group_id, event[:group_id] }
    it { assert_equal error, event[:error] }
  end

  context "when error handling handler contains error" do
    let(:tracked_errors) { [] }

    before do
      monitor.subscribe("error.occurred") do |event|
        next unless event[:type] == "librdkafka.error"

        raise
      end

      local_errors = tracked_errors

      monitor.subscribe("error.occurred") do |event|
        local_errors << event
      end
    end

    it "expect to contain in, notify and continue as we do not want to crash rdkafka" do
      callback.call(client_name, error)

      assert_equal(
        %w[librdkafka.error callbacks.error.error],
        tracked_errors.map { |event| event[:type] }
      )
    end
  end
end
