# frozen_string_literal: true

# karafka topics migrate should exit with 2 when only the configuration of an existing topic was
# aligned and detailed exit codes are turned on

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 1, 1)

draw_topics(create_topics: false) do
  topic(DT.topics[0]) do
    partitions 1
    config(
      "retention.ms": 86_500_000
    )
  end
end

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    active(false)
  end
end

ARGV[0] = "topics"
ARGV[1] = "migrate"
ARGV[2] = "--detailed_exitcode"

Karafka::Cli.start
