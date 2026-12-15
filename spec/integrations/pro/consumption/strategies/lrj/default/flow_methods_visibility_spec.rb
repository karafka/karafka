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

# Long-running job consumer flow methods (pause, resume, seek, revoked?, retrying?, attempt,
# retry_after_pause) work from within the consumer but are not callable on it from the outside

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumers] << self
    DT[:attempts] << attempt

    pause(:consecutive, 100)
    resume
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
  end
end

produce(DT.topic, "")

start_karafka_and_wait_until do
  DT.key?(:consumers)
end

consumer = DT[:consumers].first

%i[pause resume seek revoked? retrying? attempt retry_after_pause].each do |method_name|
  assert_equal false, consumer.respond_to?(method_name)
  assert_equal true, consumer.respond_to?(method_name, true)
end

failed = false

begin
  consumer.pause(0)
rescue NoMethodError
  failed = true
end

assert failed
assert_equal 1, DT[:attempts].first
