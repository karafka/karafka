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

# When a filter removes the whole batch, marks in a sync way and wants to pause, a marking that raises
# should not skip the messages from the filter cursor on

setup_karafka(allow_errors: %w[consumer.idle.error]) do |config|
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
  config.max_messages = 20
  config.internal.connection.proxy.commit.wait_time = 1
end

# Rejects the first marking and all its retries
module CommitsRejecter
  def commit(tpl = nil, async = false)
    return super if async || DT[:rejected].size > 3

    DT[:rejected] << true

    raise Rdkafka::RdkafkaError.new(22)
  end
end

Rdkafka::Consumer.prepend(CommitsRejecter)

class Filter < Karafka::Pro::Processing::ConsumerGroups::Filters::Base
  attr_reader :marking_cursor

  def apply!(messages)
    @applied = false

    return if DT.key?(:filtered) || messages.size < 10

    DT[:filtered] << messages.first.offset

    @applied = true
    @marking_cursor = messages[4]
    @cursor = messages[5]
    messages.clear
  end

  def action
    applied? ? :pause : :skip
  end

  def timeout
    applied? ? 100 : nil
  end

  def mark_as_consumed?
    applied?
  end

  def marking_method
    :mark_as_consumed!
  end
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[0] << message.offset }
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    filter ->(*) { Filter.new }
  end
end

produce_many(DT.topic, DT.uuids(100))

start_karafka_and_wait_until do
  DT[0].include?(99)
end

assert_equal 4, DT[:rejected].size
assert_equal 1, DT[:filtered].size

cursor = DT[:filtered].first + 5

assert_equal [], (cursor..99).to_a - DT[0]
