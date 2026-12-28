# frozen_string_literal: true

# karafka topics migrate should exit with 2 when new topics are created and detailed exit codes are
# turned on

Consumer = Class.new(Karafka::BaseConsumer)

setup_karafka

draw_topics(create_topics: false) do
  topic(DT.topics[0]) do
    partitions 2
  end
end

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    consumer Consumer
  end
end

ARGV[0] = "topics"
ARGV[1] = "migrate"
ARGV[2] = "--detailed_exitcode"

Karafka::Cli.start
