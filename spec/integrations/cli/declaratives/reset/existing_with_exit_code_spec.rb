# frozen_string_literal: true

# karafka topics reset should exit with 2 when detailed exit codes are turned on

Consumer = Class.new(Karafka::BaseConsumer)

setup_karafka

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

clear_app_draws

draw_routes(create_topics: false) do
  topic DT.topic do
    config(partitions: 5)
    consumer Consumer
  end
end

ARGV[0] = "topics"
ARGV[1] = "reset"
ARGV[2] = "--detailed_exitcode"

Karafka::Cli.start
