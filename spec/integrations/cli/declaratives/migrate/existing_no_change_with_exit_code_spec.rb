# frozen_string_literal: true

# karafka topics migrate should exit with 0 when run again with nothing to change and detailed
# exit codes are turned on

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

capture_stdout { Karafka::Cli.start }

ARGV[2] = "--detailed_exitcode"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

assert_equal 0, DT[:status]
assert !results.include?("Created")
assert !results.include?("Updated")
