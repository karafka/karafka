# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      name: "orders_app",
      type: :consumer,
      details: { "consumer.session.timeout.ms": 60_000 },
      conflicts: []
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  {
    consumer: %i[
      consumer.assignment.interval.ms
      consumer.heartbeat.interval.ms
      consumer.session.timeout.ms
    ],
    share: %i[
      share.assignment.interval.ms
      share.auto.offset.reset
      share.delivery.count.limit
      share.heartbeat.interval.ms
      share.isolation.level
      share.partition.max.record.locks
      share.record.lock.duration.ms
      share.renew.acknowledge.enable
      share.session.timeout.ms
    ]
  }.each do |type, names|
    names.each do |name|
      context "when a #{type} group has the #{name} config" do
        before do
          config[:type] = type
          config[:details] = { name => 1 }
        end

        it { assert_predicate check, :success? }
      end
    end
  end

  context "when name is not a valid Kafka id" do
    before { config[:name] = "orders app" }

    it { refute_predicate check, :success? }
  end

  context "when name is not a string" do
    before { config[:name] = :orders_app }

    it { refute_predicate check, :success? }
  end

  context "when type is unknown" do
    before { config[:type] = :streams }

    it { refute_predicate check, :success? }
  end

  context "when details keys are not symbols" do
    before { config[:details] = { "consumer.session.timeout.ms" => 60_000 } }

    it { refute_predicate check, :success? }
  end

  context "when a config is not one of the group type" do
    before { config[:details] = { "share.record.lock.duration.ms": 60_000 } }

    it "names the config" do
      assert_equal(
        { "details.share.record.lock.duration.ms": "is not a config of this group type" },
        check.errors
      )
    end
  end

  context "when a config is unknown" do
    before { config[:details] = { "consumer.session.timeout.msx": 60_000 } }

    it { refute_predicate check, :success? }
  end

  %i[consumer share].each do |type|
    context "when a #{type} group has a Kafka Streams group config" do
      before do
        config[:type] = type
        config[:details] = { "streams.num.standby.replicas": 1 }
      end

      it "rejects it" do
        assert_equal(
          { "details.streams.num.standby.replicas": "Kafka Streams group configs are not supported" },
          check.errors
        )
      end
    end
  end

  context "when a config was declared with different values" do
    before { config[:conflicts] = [:"consumer.session.timeout.ms"] }

    it "names the config" do
      assert_equal(
        { "details.consumer.session.timeout.ms": "is declared more than once with different values" },
        check.errors
      )
    end
  end

  context "when the group was declared with both types" do
    before { config[:conflicts] = [:type] }

    it "names the type" do
      assert_equal(
        { type: "is declared both as a consumer group and as a share group" },
        check.errors
      )
    end
  end
end
