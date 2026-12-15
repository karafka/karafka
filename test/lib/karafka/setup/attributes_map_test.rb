# frozen_string_literal: true

describe_current do
  let(:map) { described_class }

  let(:settings) do
    {
      # Producer only
      "message.send.max.retries": 1_000,
      # Consumer only
      "max.poll.interval.ms": 2_000,
      # Both
      "ssl.crl.location": ""
    }
  end

  describe "#consumer_group" do
    let(:stripped) { described_class.consumer_group(settings) }

    it "expect to keep consumer and shared settings" do
      assert_same false, stripped.key?(:"message.send.max.retries")
      assert_equal 2_000, stripped[:"max.poll.interval.ms"]
      assert_equal "", stripped[:"ssl.crl.location"]
    end
  end

  describe "#consumer (legacy alias)" do
    let(:stripped) { described_class.consumer(settings) }

    it "expect to behave exactly as #consumer_group" do
      assert_equal described_class.consumer_group(settings), stripped
    end
  end

  describe "#share_group" do
    let(:stripped) { described_class.share_group(share_settings) }

    let(:share_settings) do
      {
        # Share specific
        "share.acknowledgement.mode": "explicit",
        "max.poll.records": 250,
        # Consumer-group specific - filtered out of the shared settings set for share consumers
        "auto.offset.reset": "earliest",
        "enable.auto.offset.store": false,
        "group.instance.id": "s1",
        "partition.assignment.strategy": "range",
        # Shared
        "ssl.crl.location": "",
        # Producer only
        "message.send.max.retries": 1_000
      }
    end

    it "expect to keep share-specific and shared settings" do
      assert_equal "explicit", stripped[:"share.acknowledgement.mode"]
      assert_equal 250, stripped[:"max.poll.records"]
      assert_equal "", stripped[:"ssl.crl.location"]
    end

    it "expect to filter out consumer-group specific settings" do
      assert_same false, stripped.key?(:"auto.offset.reset")
      assert_same false, stripped.key?(:"enable.auto.offset.store")
      assert_same false, stripped.key?(:"group.instance.id")
      assert_same false, stripped.key?(:"partition.assignment.strategy")
    end

    it "expect to filter out producer-only settings" do
      assert_same false, stripped.key?(:"message.send.max.retries")
    end
  end

  describe "#producer" do
    let(:stripped) { described_class.producer(settings) }

    it "expect to keep producer and shared settings" do
      assert_same false, stripped.key?(:"max.poll.interval.ms")
      assert_equal 1_000, stripped[:"message.send.max.retries"]
      assert_equal "", stripped[:"ssl.crl.location"]
    end
  end

  describe "#generate" do
    let(:generated_list) { described_class.generate }

    it "expect to have correct settings for both consumer and producer" do
      # librdkafka classifies share-consumer-only options (`max.poll.records`,
      # `share.acknowledgement.mode`) under the generic consumer (`C`) scope, so the generated
      # consumer set is the union of the regular consumer-group and share-group attributes.
      consumer = (described_class::CONSUMER_GROUP | described_class::SHARE_GROUP).sort

      assert_equal consumer, generated_list[:consumer]
      assert_equal described_class::PRODUCER, generated_list[:producer]
    end
  end

  # Drift protection for the share scope. The #generate test above guards CONSUMER_GROUP against
  # new librdkafka options; these invariants extend that guard to SHARE_GROUP: when
  # CONSUMER_GROUP gains a new attribute, this test fails until the attribute is consciously
  # added either to SHARE_GROUP or to the excluded list below.
  describe "share group scope drift protection" do
    # Attributes deliberately not part of the share scope: consumer-group only concepts (offset
    # commits and resets, client-side assignment, static group membership) plus properties the
    # librdkafka 2.15.0 CONFIGURATION.md marks as not supported for share consumers
    let(:consumer_group_only) do
      %i[
        auto.commit.enable
        auto.commit.interval.ms
        auto.offset.reset
        consume_cb
        enable.auto.commit
        enable.auto.offset.store
        enable.partition.eof
        fetch.error.backoff.ms
        fetch.queue.backoff.ms
        group.instance.id
        group.remote.assignor
        isolation.level
        message.copy.max.bytes
        offset_commit_cb
        partition.assignment.strategy
        queued.max.messages.kbytes
        queued.min.messages
        rebalance_cb
        topic.blacklist
      ]
    end

    let(:share_group_only) do
      %i[
        max.poll.records
        share.acknowledgement.mode
      ]
    end

    it "expect every consumer-group attribute to be shared or explicitly excluded" do
      # Attributes present for consumer groups but not for share groups are either consumer-group
      # only features or the shared attributes we explicitly exclude for share consumers (CG
      # protocol / offset management keys librdkafka rejects for the share protocol).
      assert_equal(
        (consumer_group_only + described_class::SHARE_GROUP_EXCLUDED).sort,
        (described_class::CONSUMER_GROUP - described_class::SHARE_GROUP).sort
      )
    end

    it "expect share-only attributes to be exactly the share-specific ones" do
      assert_equal(
        share_group_only.sort,
        (described_class::SHARE_GROUP - described_class::CONSUMER_GROUP).sort
      )
    end
  end
end
