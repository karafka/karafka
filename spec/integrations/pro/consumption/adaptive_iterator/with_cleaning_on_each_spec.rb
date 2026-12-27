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

# With the adaptive iterator active, the consumer's `#each` must forward the Cleaner `clean:`
# keyword to the messages batch. With `clean_after_yielding` off, the iterator does not clean on
# its own, so cleaning can only come from the forwarded `clean: true`.

setup_karafka do |config|
  config.max_messages = 100
end

class Consumer < Karafka::BaseConsumer
  def consume
    each(clean: true) do |message|
      DT[:offsets] << message.offset
    end

    # Append per batch: the iterator can split these messages across batches, so assigning the
    # flags here would keep only the last batch and leave the earlier ones unchecked.
    messages.each { |message| DT[:cleaned] << message.cleaned? }
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    adaptive_iterator(
      active: true,
      clean_after_yielding: false
    )
  end
end

produce_many(DT.topic, DT.uuids(10))

start_karafka_and_wait_until do
  DT[:offsets].size >= 10
end

assert_equal (0..9).to_a, DT[:offsets]
# Compares the count and every flag at once, so a run that cleaned nothing or only part of the
# batch fails. `all?` on its own would also pass on an empty array.
assert_equal Array.new(10, true), DT[:cleaned]
