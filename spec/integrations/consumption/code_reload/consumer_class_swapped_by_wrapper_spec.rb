# frozen_string_literal: true

# When consumer persistence is off, the listener builds the consumer instance for each batch
# before the worker runs the code reloader (worker_job_call_wrapper). When the reloader reloads
# the consumer code, the batch scheduled before the reload must still run on the reloaded
# class. Karafka rebuilds the consumer inside the wrapper when the topic consumer class has
# changed and moves the batch state to the new instance.

# Stands in for the Rails code reloader: once the main thread flags a consumer code change,
# the next wrap swaps the Consumer constant for its reloaded version, the way Zeitwerk does.
class Reloader
  def self.wrap
    if DT[:changed].size == 1 && DT[:swapped].empty?
      DT[:swapped] << true
      Object.class_eval { remove_const(:Consumer) }
      Object.const_set(:Consumer, ConsumerReloaded)
    end

    yield
  end
end

setup_karafka do |config|
  config.consumer_persistence = false
  config.internal.processing.worker_job_call_wrapper = Reloader
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:versions] << 1
  end
end

# Version of the Consumer class that the reloader swaps in
class ConsumerReloaded < Karafka::BaseConsumer
  def consume
    DT[:versions] << 2
    DT[:used] << used?
    DT[:same_producer] << producer.equal?(Karafka.producer)
    DT[:strategy] << singleton_class.include?(Karafka::Processing::ConsumerGroups::Strategies::Default)
    DT[:offsets] << messages.map(&:offset)
    mark_as_consumed(messages.last)
  end
end

draw_routes(Consumer)

produce(DT.topic, "1")

start_karafka_and_wait_until do
  if DT[:changed].empty? && DT[:versions].size == 1
    DT[:changed] << 1
    produce(DT.topic, "2")
  end

  DT[:versions].size >= 2
end

assert_equal [1, 2], DT[:versions]
assert_equal [[1]], DT[:offsets]
assert_equal [true], DT[:used]
assert_equal [true], DT[:same_producer]
assert_equal [true], DT[:strategy]
assert_equal 2, fetch_next_offset
