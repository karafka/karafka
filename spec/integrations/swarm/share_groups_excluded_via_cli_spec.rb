# frozen_string_literal: true

# `karafka swarm --exclude_share_groups <name>` should parse the flag, pass the supervisor share
# groups guard, fork the nodes and consume with the consumer groups of an app whose routing also
# has a share group.

setup_karafka

READER, WRITER = IO.pipe

class Consumer < Karafka::BaseConsumer
  def consume
    WRITER.puts(topic.name)
    WRITER.flush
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

produce_many(DT.topic, DT.uuids(1))

ARGV.replace(["swarm", "--exclude_share_groups", DT.groups[1]])

Thread.new do
  wait_until(mode: :swarm) do
    DT[:consumed] << READER.gets.strip
  end
end

Karafka::Cli.start

ARGV.clear

assert_equal [DT.topic], DT[:consumed]
