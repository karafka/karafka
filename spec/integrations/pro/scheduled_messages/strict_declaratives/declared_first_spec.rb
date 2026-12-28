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
# With strict declarative topics, scheduled messages declared in the declaratives before routing
# should pass the check and `karafka topics create` should create their topics with the feature
# configuration and matched partition counts

setup_karafka do |config|
  config.strict_declarative_topics = true
end

states_topic = "#{DT.topics[0]}#{Karafka::App.config.scheduled_messages.states_postfix}"

Karafka::App.declaratives.draw do
  scheduled_messages(DT.topics[0])
end

draw_routes(create_topics: false) do
  scheduled_messages(DT.topics[0])
end

Karafka::Cli::Topics::Create.new.call

resources = [DT.topics[0], states_topic].map do |name|
  Karafka::Admin::Configs::Resource.new(type: :topic, name: name)
end

messages, states = Karafka::Admin::Configs.describe(*resources)

[messages, states].each do |topic|
  configs = topic.configs.to_h { |config| [config.name, config.value] }

  assert_equal "compact", configs["cleanup.policy"]
  assert_equal "0.1", configs["min.cleanable.dirty.ratio"]
end

assert_equal 5, Karafka::Admin.topic_info(DT.topics[0])[:partition_count]
assert_equal 5, Karafka::Admin.topic_info(states_topic)[:partition_count]
