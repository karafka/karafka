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
# With strict declarative topics, recurring tasks declared in the declaratives before routing
# should pass the check and `karafka topics create` should create their topics with the feature
# configuration

setup_karafka do |config|
  config.strict_declarative_topics = true
end

topics_cfg = Karafka::App.config.recurring_tasks.topics

Karafka::App.declaratives.draw do
  recurring_tasks(true)
end

draw_routes(create_topics: false) do
  recurring_tasks(true)
end

Karafka::Cli::Topics::Create.new.call

resources = [topics_cfg.schedules.name, topics_cfg.logs.name].map do |name|
  Karafka::Admin::Configs::Resource.new(type: :topic, name: name)
end

schedules, logs = Karafka::Admin::Configs.describe(*resources)

configs = ->(topic) { topic.configs.to_h { |config| [config.name, config.value] } }

assert_equal "compact,delete", configs.call(schedules)["cleanup.policy"]
assert_equal "86400000", configs.call(schedules)["retention.ms"]
assert_equal "delete", configs.call(logs)["cleanup.policy"]
assert_equal "604800000", configs.call(logs)["retention.ms"]
