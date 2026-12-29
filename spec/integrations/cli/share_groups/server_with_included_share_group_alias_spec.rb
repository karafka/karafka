# frozen_string_literal: true

# `karafka server --include_share_groups <name>` (the alias of `--share_groups`) should run only
# the named one of the share groups: it consumes, while the other share group does not.

setup_karafka

class ShareConsumer < Karafka::ShareConsumer
  def consume
    messages.each do |message|
      DT[topic.name] << message.raw_payload
      mark_as_accepted(message)
    end
  end
end

draw_routes(create_topics: false) do
  share_group DT.groups[1] do
    topic DT.topics[1] do
      consumer ShareConsumer
    end
  end

  share_group DT.groups[2] do
    topic DT.topics[2] do
      consumer ShareConsumer
    end
  end
end

setup_share_group(DT.topics[1], DT.groups[1])
setup_share_group(DT.topics[2], DT.groups[2])

payloads = DT.uuids(2)
produce_many(DT.topics[1], DT.uuids(2))
produce_many(DT.topics[2], payloads)

Karafka.monitor.subscribe("connection.listener.before_fetch_loop") do |event|
  DT[:groups] << event[:subscription_group].group.name
end

ARGV.replace(["server", "--include_share_groups", DT.groups[2]])

Thread.new { wait_until { DT[DT.topics[2]].size >= 2 } }

Karafka::Cli.start

ARGV.clear

assert_equal payloads.sort, DT[DT.topics[2]].sort
assert_equal [DT.groups[2]], DT[:groups].uniq
