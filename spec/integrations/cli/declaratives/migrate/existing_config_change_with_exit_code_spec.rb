# frozen_string_literal: true

# karafka topics migrate should exit with 2 when only the configuration of an existing topic was
# aligned and detailed exit codes are turned on

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 1, 1)

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    active(false)
    config(
      partitions: 1,
      "retention.ms": 86_500_000
    )
  end
end

ARGV[0] = "topics"
ARGV[1] = "migrate"
ARGV[2] = "--detailed_exitcode"

Karafka::Cli.start
