# frozen_string_literal: true

# `karafka server --exclude-share-groups <name>` (the dash form) should parse the flag, pass the
# share groups guard and consume with the consumer groups of an app whose routing also has a share
# group.

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.raw_payload }
  end
end

draw_topics do
  topic DT.topic do
    partitions 1
  end
end

draw_routes(create_topics: false) do
  consumer_group DT.group do
    topic DT.topic do
      consumer Consumer
    end
  end

  share_group DT.groups[1] do
    topic DT.topics[1] do
      consumer Class.new(Karafka::ShareConsumer)
    end
  end
end

payloads = DT.uuids(2)
produce_many(DT.topic, payloads)

ARGV.replace(["server", "--exclude-share-groups", DT.groups[1]])

Thread.new { wait_until { DT[:consumed].size >= 2 } }

Karafka::Cli.start

ARGV.clear

assert_equal payloads, DT[:consumed]
