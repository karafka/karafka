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

# karafka groups align should set routing group_config on the group.id of each parallel segment,
# not on the consumer group name the segments are built from

setup_karafka

draw_routes(create_topics: false) do
  consumer_group DT.group do
    parallel_segments(
      count: 2,
      partitioner: ->(message) { message.key }
    )

    group_config "consumer.session.timeout.ms" => 60_000

    topic DT.topic do
      consumer Karafka::BaseConsumer
    end
  end
end

segment_ids = Karafka::App.routes.map(&:id)

assert_equal 2, segment_ids.size
assert_equal segment_ids.sort, Karafka::App.declaratives.groups.map(&:name).sort

ARGV[0] = "groups"
ARGV[1] = "align"

capture_stdout { Karafka::Cli.start }

resources = (segment_ids + [DT.group]).map do |group_id|
  Karafka::Admin::Configs::Resource.new(type: :group, name: group_id)
end

expected = segment_ids.to_h { |segment_id| [segment_id, { "consumer.session.timeout.ms" => "60000" }] }
expected[DT.group] = {}

overrides = nil

# Group configs reach the describe result with a short delay
100.times do
  overrides = Karafka::Admin::Configs.describe(resources).to_h do |resource|
    set = resource.configs.select { |config| config.source == :group_config }

    [resource.name, set.to_h { |config| [config.name, config.value] }]
  end

  break if overrides == expected

  sleep(0.1)
end

segment_ids.each do |segment_id|
  assert_equal({ "consumer.session.timeout.ms" => "60000" }, overrides[segment_id])
end

assert_equal({}, overrides[DT.group])
