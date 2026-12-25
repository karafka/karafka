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

# Karafka should match patterns from the beginning of the topic name. A topic that matches an
# earlier Active Job pattern only in the middle of its name must go to the consumer of the
# pattern that matches it from the start, not to the Active Job consumer.

setup_karafka do |config|
  config.kafka[:"allow.auto.create.topics"] = true
  config.kafka[:"topic.metadata.refresh.interval.ms"] = 2_000
end

setup_active_job

class Consumer < Karafka::BaseConsumer
  def consume
    DT[0] = topic.name
  end
end

draw_routes(create_topics: false) do
  active_job_pattern(/jobs_#{DT.topics[0]}/)

  pattern(/#{DT.topics[1]}_tenant/) do
    consumer Consumer
  end
end

TOPIC_NAME = "#{DT.topics[1]}_tenant_jobs_#{DT.topics[0]}"

start_karafka_and_wait_until do
  unless @created
    sleep(5)
    Karafka::Admin.create_topic(TOPIC_NAME, 1, 1)
    produce_many(TOPIC_NAME, DT.uuids(1))
    @created = true
  end

  DT.key?(0)
end

assert_equal TOPIC_NAME, DT[0]
