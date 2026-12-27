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

# The swarm supervisor reports the patterns at warmup, before it forks any node. A node must
# stay silent because its supervisor already reported the very same routes. The pipe carries
# one line per event with the pid that wrote it: the reporter subscribed before this spec, so
# a node that reported would write its report line before its own running line.

setup_karafka do |config|
  config.swarm.nodes = 2
end

READER, WRITER = IO.pipe

Karafka.monitor.subscribe("routing.pattern.incompatible") do
  WRITER.puts("report:#{Process.pid}")
end

Karafka.monitor.subscribe("app.running") do
  WRITER.puts("running:#{Process.pid}")
end

class Consumer < Karafka::BaseConsumer
  def consume
  end
end

# The second part of the pattern is a topic every engine matches the way Ruby does, so the
# subscription has something to match. The `\d` part is what we report: glibc reads it as a `d`.
matched = "#{DT.topics[0]}-match"

Karafka::Admin.create_topic(matched, 1, 1)

draw_routes(create_topics: false) do
  pattern(/#{DT.topics[0]}-\d|#{matched}/) do
    consumer Consumer
  end
end

lines = []

start_karafka_and_wait_until(mode: :swarm) do
  # A plain `gets` would block past the time limit of the wait when no line arrives
  lines << READER.gets.chomp if READER.wait_readable(0)
  lines.grep(/^running:/).map { |line| line.split(":").last }.uniq.size >= 2
end

reports = lines.grep(/^report:/).map { |line| line.split(":").last }
running = lines.grep(/^running:/).map { |line| line.split(":").last }.uniq

assert_equal [Process.pid.to_s], reports
assert_equal 2, running.size, lines.join
assert_equal [], running & reports
