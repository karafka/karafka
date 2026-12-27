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

# Parallel segments built with an all-digit merge_key should get proper names, ids and origin

setup_karafka

draw_routes(create_topics: false) do
  consumer_group "#{DT.group}-app" do
    parallel_segments(
      count: 2,
      merge_key: "1",
      partitioner: ->(message) { message.key }
    )

    topic DT.topic do
      consumer Karafka::BaseConsumer
    end
  end
end

origin = "#{DT.group}-app"

assert_equal ["#{origin}10", "#{origin}11"], Karafka::App.routes.map(&:name)
assert_equal [0, 1], Karafka::App.routes.map(&:segment_id)
assert_equal [origin], Karafka::App.routes.map(&:segment_origin).uniq

clear_app_draws

draw_routes(create_topics: false) do
  consumer_group "#{DT.group}-app" do
    parallel_segments(
      count: 2,
      merge_key: "0",
      partitioner: ->(message) { message.key }
    )

    topic DT.topic do
      consumer Karafka::BaseConsumer
    end
  end
end

assert_equal ["#{origin}00", "#{origin}01"], Karafka::App.routes.map(&:name)
assert_equal [0, 1], Karafka::App.routes.map(&:segment_id)
assert_equal [origin], Karafka::App.routes.map(&:segment_origin).uniq

clear_app_draws

draw_routes(create_topics: false) do
  consumer_group "#{DT.group}-app" do
    parallel_segments(
      count: 2,
      merge_key: "11",
      partitioner: ->(message) { message.key }
    )

    topic DT.topic do
      consumer Karafka::BaseConsumer
    end
  end
end

assert_equal ["#{origin}110", "#{origin}111"], Karafka::App.routes.map(&:name)
assert_equal [0, 1], Karafka::App.routes.map(&:segment_id)
assert_equal [origin], Karafka::App.routes.map(&:segment_origin).uniq

clear_app_draws

draw_routes(create_topics: false) do
  consumer_group "#{DT.group}-app1" do
    parallel_segments(
      count: 12,
      merge_key: "1",
      partitioner: ->(message) { message.key }
    )

    topic DT.topic do
      consumer Karafka::BaseConsumer
    end
  end
end

origin = "#{DT.group}-app1"

assert_equal (0...12).map { |i| "#{origin}1#{i}" }, Karafka::App.routes.map(&:name)
assert_equal (0...12).to_a, Karafka::App.routes.map(&:segment_id)
assert_equal [origin], Karafka::App.routes.map(&:segment_origin).uniq

clear_app_draws
