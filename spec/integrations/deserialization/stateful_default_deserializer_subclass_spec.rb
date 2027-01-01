# frozen_string_literal: true

# Karafka should allow a subclass of a default deserializer to keep its own state

class CountingDeserializer < Karafka::Deserializers::Payload
  def call(message)
    @count ||= 0
    @count += 1

    super
  end
end

setup_karafka

messages = Array.new(10) { |i| { "id" => i }.to_json }

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[0] << message.payload
    end
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    deserializer CountingDeserializer.new
  end
end

produce_many(DT.topic, messages)

start_karafka_and_wait_until do
  DT[0].size >= 10
end

assert_equal (0..9).map { |i| { "id" => i } }, DT[0]
