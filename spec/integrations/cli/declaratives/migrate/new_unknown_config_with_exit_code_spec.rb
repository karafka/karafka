# frozen_string_literal: true

# karafka topics migrate with detailed exit code should exit with 1 and create nothing when a topic
# that would be created has configuration unknown to the cluster

setup_karafka

draw_topics(create_topics: false) do
  topic(DT.topics[0]) do
    partitions 1
  end

  topic(DT.topics[1]) do
    partitions 1
    config(
      "retention.msx": 86_400_000
    )
  end
end

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    active false
  end

  topic DT.topics[1] do
    active false
  end
end

ARGV[0] = "topics"
ARGV[1] = "migrate"
ARGV[2] = "--detailed_exitcode"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

topics_names = Karafka::Admin.cluster_info.topics.map { |topic| topic[:topic_name] }

assert_equal 1, DT[:status]
assert results.include?("configuration unknown to the cluster: retention.msx")
assert !topics_names.include?(DT.topics[0])
assert !topics_names.include?(DT.topics[1])
