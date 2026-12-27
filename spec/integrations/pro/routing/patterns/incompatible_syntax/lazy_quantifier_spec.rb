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
# imply any license or right beyond what is expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

# A lazy quantifier after `+` is reported at boot on the classic protocol because libc reads
# the `?` as a quantifier of its own and makes the repetition optional. This spec creates a
# topic that libc then matches and Ruby does not, so the report must arrive before the
# subscription group starts looping on not finding that topic in the routing.

strio = StringIO.new

# The group loops on the topic libc matched and Ruby did not: both the assignment of that
# topic and the rollback of the failed assignment fail on it. We let those errors through
# instead of the framework exiting the process on them
setup_karafka(
  allow_errors: %w[
    callbacks.rebalance.partitions_assigned.error
    callbacks.rebalance.partitions_revoked.error
  ]
) do |config|
  config.logger = Logger.new(strio)
  config.kafka[:"topic.metadata.refresh.interval.ms"] = 2_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << topic.name
  end
end

Karafka.monitor.subscribe("routing.pattern.incompatible") do |event|
  DT[:reports] << [event[:protocol], event[:findings]]
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

# The trailing dash is what makes the topic match on libc and not in Ruby: libc reads `-.+?$`
# as `-(.+)?$`, so the dash alone is enough for it
diverged = "#{DT.topics[0]}-"

Karafka::Admin.create_topic(diverged, 1, 1)

draw_routes(create_topics: false) do
  pattern(/^#{DT.topics[0]}-.+?$/) do
    consumer Consumer
  end
end

start_karafka_and_wait_until do
  DT[:reports].any? && DT[:errors].any?
end

assert_equal [[:classic, [{ syntax: "+?", suggestion: "+" }]]], DT[:reports].uniq
assert DT[:errors].any? { |error| error.is_a?(Karafka::Errors::TopicNotFoundError) }, DT[:errors].inspect
assert strio.string.include?("may be read differently by the libc of this host: +? (use +)")
