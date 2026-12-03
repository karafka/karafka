# frozen_string_literal: true

# `karafka server --share_groups <name>` should fail with the share-groups-not-implemented error,
# because share groups cannot be run yet.

setup_karafka(allow_errors: %w[runner.call.error])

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
end

ARGV.replace(["server", "--share_groups", DT.groups[1]])

guarded = []

begin
  Karafka::Cli.start
rescue Karafka::Errors::ShareGroupsNotImplementedError => e
  assert e.message.include?(DT.groups[1]), e.message

  guarded << true
end

ARGV.clear

assert_equal 1, guarded.size
