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

# When strict declarative topics validation is enabled, the DLQ topic of a share-group topic needs
# an active declaration from `declaratives.draw`, the same as the share-group topic itself.

setup_karafka do |config|
  config.strict_declarative_topics = true
end

# A declared share-group topic with a declared DLQ topic passes the check
draw_topics(create_topics: false) do
  topic "share-topic" do
    partitions 1
  end

  topic "share-dlq" do
    partitions 1
  end
end

draw_routes(create_topics: false) do
  share_group "sg" do
    topic "share-topic" do
      active(false)
      consumer Class.new(Karafka::ShareConsumer)
      dead_letter_queue(topic: "share-dlq", max_retries: 1)
    end
  end
end

assert_equal 1, Karafka::App.routes.size

clear_app_draws

# A declared share-group topic with an undeclared DLQ topic fails the check
draw_topics(create_topics: false) do
  topic "share-topic2" do
    partitions 1
  end
end

failed = false

begin
  draw_routes(create_topics: false) do
    share_group "sg2" do
      topic "share-topic2" do
        active(false)
        consumer Class.new(Karafka::ShareConsumer)
        dead_letter_queue(topic: "undeclared-dlq", max_retries: 1)
      end
    end
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  failed = e.message.include?("undeclared-dlq") && !e.message.include?("share-topic2")
end

assert failed
