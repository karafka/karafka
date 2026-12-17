# frozen_string_literal: true

# karafka topics align should exit with 0 when there is nothing to align and detailed exit codes
# are turned on

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 1, 1)

draw_topics(create_topics: false) do
  topic(DT.topics[0]) do
    partitions 1
  end
end

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    active(false)
  end
end

ARGV[0] = "topics"
ARGV[1] = "align"
ARGV[2] = "--detailed_exitcode"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

assert_equal 0, DT[:status]
assert results.include?("there are no configurations to align")
