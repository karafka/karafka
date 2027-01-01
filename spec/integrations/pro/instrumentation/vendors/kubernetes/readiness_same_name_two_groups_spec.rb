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

# The Pro connection manager groups multiplexed listeners by subscription group name only,
# across consumer groups. With the same multiplexed subscription group name in two consumer
# groups, it starts the boot set of the merged family - all in the first consumer group -
# and the groups of the second one never start. The readiness probe must become ready on
# exactly that started set instead of waiting forever for the groups that never poll.

require "net/http"
require "karafka/instrumentation/vendors/kubernetes/readiness_listener"

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << true
  end
end

listener = Karafka::Instrumentation::Vendors::Kubernetes::ReadinessListener.new(
  hostname: "127.0.0.1",
  port: 9030
)

Karafka.monitor.subscribe(listener)

Thread.new do
  sleep(0.1) until Karafka::App.running?
  sleep(0.5) # Give a bit of time for the tcp server to start after the app starts running

  until Karafka::App.stopping?
    sleep(0.1)

    uri = URI.parse("http://127.0.0.1:9030/")
    response = Net::HTTP.get_response(uri)

    DT[:probing] << response.code
    DT[:bodies] << response.body
  end
end

draw_routes do
  %w[a b].each_with_index do |name, index|
    consumer_group "#{DT.topic}-#{name}" do
      subscription_group("mx") do
        multiplexing(min: 1, max: 4, boot: 2)

        topic DT.topics[index] do
          consumer Consumer
        end
      end
    end
  end
end

produce(DT.topics[0], "1")
produce(DT.topics[1], "1")

start_karafka_and_wait_until do
  DT[:probing].include?("200")
end

assert DT[:probing].include?("200")

# Assert on a ready snapshot: the very last probe could race the shutdown transition, so we
# pick the last body that reported healthy.
ready = DT[:bodies].map { |body| JSON.parse(body) }.select { |b| b["status"] == "healthy" }
last = ready.last

assert !last.nil?
assert_equal "healthy", last["status"]
assert_equal true, last["ready"]
# The merged "mx" family starts its two boot groups, both in consumer group a. The groups
# of consumer group b never start, so they must not be expected.
assert_equal 2, last["expected_subscription_groups"]
assert_equal 2, last["polled_subscription_groups"]
