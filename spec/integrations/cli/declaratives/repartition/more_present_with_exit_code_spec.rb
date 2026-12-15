# frozen_string_literal: true

# karafka topics repartition should exit with 0 when there are already more or equal partitions
# and detailed exit codes are turned on

Consumer = Class.new(Karafka::BaseConsumer)

setup_karafka

draw_topics(create_topics: false) do
  topic(DT.topics[0]) do
    partitions 5
  end

  topic(DT.topics[1]) do
    partitions 5
  end
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
  end

  topic DT.topics[1] do
    consumer Consumer
  end
end

clear_app_draws

draw_topics(create_topics: false) do
  topic(DT.topics[0]) do
    partitions 5
  end

  topic(DT.topics[1]) do
    partitions 1
  end
end

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    consumer Consumer
  end

  topic DT.topics[1] do
    consumer Consumer
  end
end

ARGV[0] = "topics"
ARGV[1] = "repartition"
ARGV[2] = "--detailed_exitcode"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

assert_equal 0, DT[:status]
assert !results.include?("Created")
