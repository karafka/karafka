# frozen_string_literal: true

# A declared topic with bootstrap servers other than the default ones belongs to a secondary
# cluster and the topics commands should not run anything against it

Consumer = Class.new(Karafka::BaseConsumer)

setup_karafka

draw_topics(create_topics: false) do
  topic DT.topics[0] do
    # Any deviation in bootstrap.servers should cause karafka to consider this a different cluster
    bootstrap_servers "127.0.0.1:9091"
  end

  topic DT.topics[1]
end

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    kafka("bootstrap.servers": "127.0.0.1:9091")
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

# Topic should not exist because it should belong to a non-default cluster
assert !cluster_topics.include?(DT.topics[0])
assert cluster_topics.include?(DT.topics[1])
