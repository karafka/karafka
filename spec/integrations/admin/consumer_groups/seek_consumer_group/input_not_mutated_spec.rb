# frozen_string_literal: true

# Seeking must not change the Hash passed to it: its offset values stay as given and a frozen
# Hash must not raise

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[0] << message.offset
    end
  end
end

draw_routes(Consumer)

10.times { produce(DT.topic, "") }

start_karafka_and_wait_until do
  DT[0].size >= 10
end

offsets = { DT.topic => { 0 => "earliest" } }

Karafka::Admin.seek_consumer_group(DT.group, offsets)

assert_equal({ DT.topic => { 0 => "earliest" } }, offsets)
assert_equal 0, fetch_next_offset

frozen_offsets = { DT.topic => { 0 => "latest" }.freeze }.freeze

Karafka::Admin.seek_consumer_group(DT.group, frozen_offsets)

assert_equal 10, fetch_next_offset
