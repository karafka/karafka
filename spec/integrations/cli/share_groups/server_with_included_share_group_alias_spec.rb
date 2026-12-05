# frozen_string_literal: true

# `karafka server --include_share_groups <name>` (the alias of `--share_groups`) should run only
# the named share group, so it should fail with the share-groups-not-implemented error naming that
# group, because share groups cannot be run yet.

setup_karafka

draw_routes(create_topics: false) do
  consumer_group DT.group do
    topic DT.topic do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end

  share_group DT.groups[1] do
    topic DT.topics[1] do
      consumer Class.new(Karafka::ShareConsumer)
    end
  end

  share_group DT.groups[2] do
    topic DT.topics[2] do
      consumer Class.new(Karafka::ShareConsumer)
    end
  end
end

ARGV.replace(["server", "--include_share_groups", DT.groups[2]])

guarded = []

begin
  Karafka::Cli.start
rescue Karafka::Errors::ShareGroupsNotImplementedError => e
  assert e.message.include?("'#{DT.groups[2]}'"), e.message

  guarded << true
end

ARGV.clear

assert_equal 1, guarded.size
