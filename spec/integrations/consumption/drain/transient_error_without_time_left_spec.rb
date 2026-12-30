# frozen_string_literal: true

# When a transient error (e.g. a timeout) comes behind a message and the batch has no time left,
# Karafka should not report it or reset the client, as the first attempt of a blocking poll is
# always retried, and it should consume all the messages with no gap. With a low `max_wait_time`
# this is the case users hit.
#
# The error is injected into whichever poll call comes after the first message, so the spec does
# not depend on whether that call is a blocking poll or a drain.

MESSAGES = 100

setup_karafka do |config|
  config.max_wait_time = 100
end

TIMED_OUT = Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT)

module InjectedTimeout
  def poll(timeout_ms)
    raise TIMED_OUT if inject?

    message = super
    DT[:polled] = true if message
    message
  end

  def poll_batch_nb(timeout_ms = 0, max_items: 100)
    return super unless inject?

    DT[:drained] = true

    [TIMED_OUT, *super]
  end

  private

  def inject?
    return false unless DT.key?(:polled)
    return false if DT.key?(:injected)

    DT[:injected] = true
  end
end

Rdkafka::Consumer.prepend(InjectedTimeout)

Karafka.monitor.subscribe("client.reset") do
  DT[:resets] << true
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:offsets] << message.offset }
  end
end

draw_routes(Consumer)
produce_many(DT.topic, DT.uuids(MESSAGES))

start_karafka_and_wait_until do
  DT[:offsets].include?(MESSAGES - 1)
end

assert DT.key?(:injected)
assert DT[:resets].empty?
assert_equal (0...MESSAGES).to_a, DT[:offsets].uniq.sort
