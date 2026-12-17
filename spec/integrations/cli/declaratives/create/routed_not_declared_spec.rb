# frozen_string_literal: true

# karafka topics create should create only declared topics and skip routed topics that are not
# declared

Consumer = Class.new(Karafka::BaseConsumer)

setup_karafka

draw_topics(create_topics: false) do
  topic(DT.topics[0])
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
ARGV[1] = "create"

Karafka::Cli.start

cluster_topics = Karafka::Admin.cluster_info.topics.map { |topic| topic.fetch(:topic_name) }

assert cluster_topics.include?(DT.topics[0])
assert !cluster_topics.include?(DT.topics[1])
