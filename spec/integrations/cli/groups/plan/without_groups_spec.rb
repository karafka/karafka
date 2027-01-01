# frozen_string_literal: true

# karafka groups plan should do nothing and exit with 0 when no groups are declared

setup_karafka

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Karafka::BaseConsumer
  end
end

ARGV[0] = "groups"
ARGV[1] = "plan"
ARGV[2] = "--detailed-exitcode"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

assert_equal 0, DT[:status]
assert results.include?("No declarative consumer groups or share groups exist")
