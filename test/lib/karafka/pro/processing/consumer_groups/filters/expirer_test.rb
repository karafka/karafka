# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

describe_current do
  let(:expirer) { described_class.new(500, topic, 0) }

  let(:topic) { build(:routing_topic) }
  let(:messages) { [build(:messages_message)] }
  let(:events) { [] }
  let(:listener) { ->(event) { events << event } }

  before { Karafka.monitor.subscribe("filtering.expired", &listener) }

  after { Karafka.monitor.unsubscribe(listener) }

  context "when all messages are fresh" do
    it "expect not to filter" do
      before = messages.dup
      expirer.apply!(messages)

      assert_equal before, messages
    end

    it "expect not to apply" do
      expirer.apply!(messages)
      assert_same false, expirer.applied?
    end

    it "expect to always skip" do
      expirer.apply!(messages)
      assert_equal :skip, expirer.action
    end

    it "expect not to instrument" do
      expirer.apply!(messages)
      assert_empty events
    end
  end

  context "when there is a message older than ttl" do
    let(:older) { build(:messages_message, timestamp: Time.now.utc - 2) }
    let(:newer) { build(:messages_message, timestamp: Time.now.utc) }

    let(:messages) { [older, newer] }

    it "expect to filter" do
      expirer.apply!(messages)
      assert_equal [newer], messages
    end

    it "expect to always skip" do
      expirer.apply!(messages)
      assert_equal :skip, expirer.action
    end

    it "expect to apply" do
      expirer.apply!(messages)
      assert_same true, expirer.applied?
    end
  end

  context "when several messages are older than ttl" do
    let(:messages) do
      [
        build(:messages_message, offset: 10, timestamp: Time.now.utc - 3),
        build(:messages_message, offset: 11, timestamp: Time.now.utc),
        build(:messages_message, offset: 12, timestamp: Time.now.utc - 2),
        build(:messages_message, offset: 13, timestamp: Time.now.utc)
      ]
    end

    before { expirer.apply!(messages) }

    it "expect to keep only fresh messages" do
      assert_equal [11, 13], messages.map(&:offset)
    end

    it "expect to instrument once with expired messages details" do
      assert_equal 1, events.size

      event = events.first

      assert_equal expirer, event[:caller]
      assert_equal topic.name, event[:topic]
      assert_equal 0, event[:partition]
      assert_equal topic.subscription_group, event[:subscription_group]
      assert_equal 2, event[:count]
      assert_equal 10, event[:first_offset]
      assert_equal 12, event[:last_offset]
      assert_equal 500, event[:ttl]
    end

    it "expect to report only the last run when applied again" do
      expirer.apply!([build(:messages_message, offset: 14, timestamp: Time.now.utc - 2)])

      assert_equal 2, events.size
      assert_equal 1, events.last[:count]
      assert_equal 14, events.last[:first_offset]
      assert_equal 14, events.last[:last_offset]
    end

    it "expect not to instrument nor stay applied when next run has nothing to expire" do
      expirer.apply!([build(:messages_message)])

      assert_equal 1, events.size
      assert_same false, expirer.applied?
    end
  end

  context "when the ttl is not an exact fraction of a second" do
    let(:expirer) { described_class.new(1_100, topic, 0) }

    # A sub-ms part under half a ms, so `round(3)` would give a different border than the
    # `round(9)` we use
    let(:now) { Time.at(1_753_910_400, 123_456).utc }

    before { Time.stubs(:now).returns(now) }

    context "when there is a message just before the border" do
      let(:messages) { [build(:messages_message, timestamp: Time.at(1_753_910_399, 23_000).utc)] }

      it "expect to filter" do
        expirer.apply!(messages)

        assert_empty messages
      end

      it "expect to apply" do
        expirer.apply!(messages)

        assert_same true, expirer.applied?
      end
    end

    context "when there is a message just after the border" do
      let(:messages) { [build(:messages_message, timestamp: Time.at(1_753_910_399, 24_000).utc)] }

      it "expect not to filter" do
        expirer.apply!(messages)

        assert_equal 1, messages.size
      end

      it "expect not to apply" do
        expirer.apply!(messages)

        assert_same false, expirer.applied?
      end
    end

    context "when a whole batch is fresh" do
      let(:messages) do
        (0...1_000).map do |i|
          build(:messages_message, timestamp: Time.at(1_753_910_400, i * 1_000).utc)
        end
      end

      let(:allocated) do
        # Warm up, so one-time allocations are not counted
        expirer.apply!(messages.dup)

        before = GC.stat(:total_allocated_objects)
        expirer.apply!(messages.dup)
        GC.stat(:total_allocated_objects) - before
      end

      # Reading a message's timestamp is a `Forwardable` delegation that allocates one object per
      # call on Ruby 3.3 and 3.4 and none on 4.0+. That read is the floor of what apply! costs per
      # message on this Ruby; the filter loop must add less than one object per message on top.
      let(:timestamp_reads) do
        messages.each { |message| message.timestamp }

        before = GC.stat(:total_allocated_objects)
        messages.each { |message| message.timestamp }
        GC.stat(:total_allocated_objects) - before
      end

      before do
        skip("GC allocation stats are not available") unless GC.stat.key?(:total_allocated_objects)
      end

      it "expect not to allocate per message" do
        assert_operator allocated, :<, timestamp_reads + 500
      end
    end
  end

  context "when the clock is ms-aligned and a message is exactly ttl old" do
    # Rounding to ns keeps a ms-aligned border where it is. `ceil(3)` would move it up a ms on
    # JRuby and expire the message. On MRI, for some ttls that are not an exact binary fraction
    # (e.g. 300 ms), ns rounding also drops the Float error of `ttl / 1_000.to_f`, so the
    # message stays where that error made the unrounded border drop it.
    before { Time.stubs(:now).returns(Time.at(1_753_910_400, 905_000).utc) }

    context "when the ttl is an exact fraction of a second" do
      let(:expirer) { described_class.new(500, topic, 0) }
      let(:messages) { [build(:messages_message, timestamp: Time.at(1_753_910_400, 405_000).utc)] }

      it "expect not to filter" do
        expirer.apply!(messages)

        assert_equal 1, messages.size
      end

      it "expect not to apply" do
        expirer.apply!(messages)

        assert_same false, expirer.applied?
      end
    end

    context "when the ttl is not an exact binary fraction of a second" do
      let(:expirer) { described_class.new(300, topic, 0) }
      let(:messages) { [build(:messages_message, timestamp: Time.at(1_753_910_400, 605_000).utc)] }

      it "expect not to filter" do
        expirer.apply!(messages)

        assert_equal 1, messages.size
      end

      it "expect not to apply" do
        expirer.apply!(messages)

        assert_same false, expirer.applied?
      end
    end
  end

  context "when the clock is 1 ns past a whole ms" do
    # The border rounding has to keep the ns: rounding to us would move the border down to the
    # whole ms and keep this expired message
    let(:expirer) { described_class.new(1_100, topic, 0) }

    before { Time.stubs(:now).returns(Time.at(1_753_910_400, 123_000_001, :nsec).utc) }

    let(:messages) { [build(:messages_message, timestamp: Time.at(1_753_910_399, 23_000).utc)] }

    it "expect to filter" do
      expirer.apply!(messages)

      assert_empty messages
    end

    it "expect to apply" do
      expirer.apply!(messages)

      assert_same true, expirer.applied?
    end
  end
end
