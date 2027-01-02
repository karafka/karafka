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

# Each karafka query action should return exactly the output fields the catalog lists for it

setup_karafka

class DeclaredFieldsConsumer < Karafka::BaseConsumer
  def consume
  end
end

draw_routes do
  topic DT.topic do
    consumer DeclaredFieldsConsumer
  end
end

# Headers and a live member, so their nested fields are returned as well
produce(DT.topic, "1", headers: { "h" => "v" })
consumer = setup_rdkafka_consumer("group.id": DT.group)
consumer.subscribe(DT.topic)
consumer.poll(100) while consumer.assignment.empty?

def returned_fields(row)
  row.flat_map do |name, value|
    nested = [value].flatten.first

    [name, *(nested.is_a?(Hash) ? nested.keys.map { |key| "#{name}.#{key}" } : [])]
  end
end

catalog = karafka_query.first["data"]["actions"]
args = {
  "lags" => ["--group_id", DT.group],
  "messages" => ["--topic_name", DT.topic, "--partition", "0"],
  "topic" => ["--topic_name", DT.topic]
}

assert_equal 6, catalog.size

catalog.each do |action|
  data = karafka_query(action["name"], *args.fetch(action["name"], [])).first["data"]

  assert_equal action["fields"].sort, returned_fields([data].flatten.first).sort
end

consumer.close
