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
# A pattern using `\Z` on the `consumer` protocol must stop the process at boot: the broker
# matches subscriptions with RE2/J, and RE2/J rejects `\Z` outright, so the subscription
# would never work. The same goes for `(?:`: RE2/J knows it, but librdkafka compiles the
# subscription with the libc of the host first and refuses to subscribe. The routing contract
# reads the protocol from the topic's `kafka` config and refuses the pattern when the routes
# are drawn.

setup_karafka do |config|
  config.kafka[:"topic.metadata.refresh.interval.ms"] = 2_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << topic.name
  end
end

guarded = []

[/#{DT.topics[0]}\Z/, /#{DT.topics[0]}(?:-[0-9]*)?/].each do |regexp|
  draw_routes(create_topics: false) do
    pattern(regexp) do
      consumer Consumer
      kafka("group.protocol": "consumer", inherit: true)
    end
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  guarded << e.message
  # The refused route stays in the builder and the next draw would report it again
  Karafka::App.routes.clear
end

assert_equal 2, guarded.size, guarded.inspect
assert guarded[0].include?("RE2/J on the broker reads differently than Ruby"), guarded[0]
assert guarded[0].include?("\\Z (instead: $)"), guarded[0]
assert guarded[1].include?("(?: (instead: (...))"), guarded[1]
