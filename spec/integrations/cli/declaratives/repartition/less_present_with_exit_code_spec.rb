# frozen_string_literal: true

# karafka topics repartition should exit with 2 when partitions were added and detailed exit codes
# are turned on

Consumer = Class.new(Karafka::BaseConsumer)

setup_karafka

draw_topics(create_topics: false) do
  topic(DT.topic) do
    partitions 1
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
  end
end

clear_app_draws

draw_topics(create_topics: false) do
  topic(DT.topic) do
    partitions 5
  end
end

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Consumer
  end
end

ARGV[0] = "topics"
ARGV[1] = "repartition"
ARGV[2] = "--detailed_exitcode"

Karafka::Cli.start
