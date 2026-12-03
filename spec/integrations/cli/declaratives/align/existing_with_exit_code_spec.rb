# frozen_string_literal: true

# karafka topics align should exit with 2 when configuration was aligned and detailed exit codes
# are turned on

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
ARGV[1] = "align"
ARGV[2] = "--detailed_exitcode"

Karafka::Cli.start
