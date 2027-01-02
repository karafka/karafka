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

# A delivery handle in its final state
class DayReloadHandle
  attr_reader :err

  def initialize(err)
    @err = err
  end

  def pending?
    false
  end

  def create_result
    Rdkafka::Producer::DeliveryReport.new(0, 0, "t", err)
  end
end

# Records what reached the target topic and the schedules log; can fail one key's targets
# or one key's tombstones
class DayReloadProducer
  attr_reader :sent, :log
  attr_accessor :fail_key, :fail_tombstone_key

  def initialize(log)
    @log = log
    @sent = []
  end

  def transactional?
    false
  end

  def produce_async(*)
    nil
  end

  def produce_many_sync(messages)
    handles = messages.map do |message|
      tombstone = message[:headers]["schedule_source_type"] == "tombstone"

      bad = if tombstone
        message[:key] == fail_tombstone_key
      else
        message[:headers]["schedule_source_key"] == fail_key
      end

      unless bad
        tombstone ? log << message : sent << message[:headers]["schedule_source_key"]
      end

      DayReloadHandle.new(bad ? Rdkafka::RdkafkaError.new(10) : nil)
    end

    err = handles.map(&:err).compact.first
    return handles unless err

    begin
      raise err
    rescue Rdkafka::RdkafkaError
      raise WaterDrop::Errors::ProduceManyError.new(handles, "produce failed")
    end
  end
end

# A schedule that failed to dispatch on the old day must still go out on the new one: the
# reload reads the schedules topic from the beginning like a restart does, so the max epoch
# that skips already-dispatched-old schedules must start over with it.
describe Karafka::Pro::ScheduledMessages::Consumer do
  let(:start) { Time.utc(2026, 1, 15, 20) }
  let(:midnight) { Time.utc(2026, 1, 16, 0, 1) }
  let(:log) { [] }
  let(:producer) { DayReloadProducer.new(log) }
  let(:deserializers) do
    Karafka::Routing::Features::ConsumerGroups::Deserializers::Config.new(
      active: true,
      payload: Karafka::Deserializers::Payload.new,
      key: Karafka::Deserializers::Key.new,
      headers: Karafka::Deserializers::Headers.new
    )
  end
  let(:pos) { [0] }

  def build_message(offset, key, headers)
    metadata = build(
      :messages_metadata,
      offset: offset,
      timestamp: start,
      raw_key: key,
      deserializers: deserializers,
      raw_headers: headers
    )

    build(:messages_message, metadata: metadata)
  end

  def add(key, epoch)
    log << {
      key: key,
      headers: {
        "schedule_schema_version" => "1.0.0",
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => epoch.to_i,
        "schedule_target_topic" => "t",
        "schedule_target_key" => key
      }
    }
  end

  def consumer_new
    consumer = Karafka::Pro::ScheduledMessages::Consumer.new
    consumer.stubs(:topic).returns(stub(name: "schedules"))
    consumer.stubs(:partition).returns(0)
    consumer.stubs(:mark_as_consumed)
    consumer.stubs(:eofed?).returns(true)
    consumer.stubs(:seek).with { |_|
      pos[0] = 0
      true
    }
    consumer.initialized
    consumer.tick
    consumer
  end

  # Feeds everything appended to the log since the last pump as one consume batch
  def pump(consumer)
    batch = log[pos[0]..].each_with_index.map do |entry, i|
      build_message(pos[0] + i, entry[:key], entry[:headers])
    end
    pos[0] = log.size
    return consumer.tick if batch.empty?

    consumer.stubs(:messages).returns(batch)
    consumer.consume
  end

  # A due at 20:01, B due at 23:00. The failure is active while the morning runs, gone at
  # midnight. B's tombstone bumps the max epoch to 22:00.
  def run_day(fail_key: nil, fail_tombstone_key: nil)
    Karafka::App.config.scheduled_messages.stubs(:producer).returns(producer)
    Time.stubs(:now).returns(start)
    add("A", start + 60)
    add("B", start + 3 * 3600)
    consumer = consumer_new
    pump(consumer)
    producer.fail_key = fail_key
    producer.fail_tombstone_key = fail_tombstone_key
    [start + 61, start + 3 * 3600 + 1, start + 3 * 3600 + 5].each do |time|
      Time.stubs(:now).returns(time)
      pump(consumer)
    end
    producer.fail_key = nil
    producer.fail_tombstone_key = nil
    5.times do |i|
      Time.stubs(:now).returns(midnight + i)
      pump(consumer)
    end
    consumer
  end

  def tombstones_for(key)
    producer.log.count do |entry|
      entry[:key] == key && entry[:headers]["schedule_source_type"] == "tombstone"
    end
  end

  it "expect to deliver a schedule whose target failed after the day reload" do
    run_day(fail_key: "A")

    assert_equal %w[A B], producer.sent.sort
  end

  it "expect to tombstone a schedule whose tombstone failed without sending its target twice" do
    run_day(fail_tombstone_key: "A")

    assert_equal %w[A B], producer.sent.sort
    assert_equal 1, tombstones_for("A")
  end

  it "expect nothing to be re-sent after a restart once the new day delivered everything" do
    run_day

    assert_equal %w[A B], producer.sent.sort

    # A fresh consumer reloads the day: the tombstones say both went out
    restart = consumer_new
    3.times do |i|
      Time.stubs(:now).returns(midnight + 60 + i)
      pump(restart)
    end

    assert_equal %w[A B], producer.sent.sort
  end
end
