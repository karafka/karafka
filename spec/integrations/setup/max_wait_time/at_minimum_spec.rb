# frozen_string_literal: true

# A root `max_wait_time` of 10 should pass setup and routing for topics that inherit it.

setup_karafka do |config|
  config.max_wait_time = 10
end

draw_routes(create_topics: false) do
  topic "max_wait_time_at_minimum" do
    consumer Class.new(Karafka::BaseConsumer)
  end
end

assert_equal 10, Karafka::App.routes.first.topics.first.max_wait_time
