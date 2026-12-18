# frozen_string_literal: true

# When consumer persistence is off and the reloaded consumer class cannot be built (here a
# SyntaxError, the way a broken consumer file surfaces through the autoloader), the rebuild
# failure must not escape to the worker: it is recorded as a regular consumption error and
# the batch is retried after the standard pause. Once the class is loadable again, the batch
# runs on the reloaded class and no offset is lost.

# Stands in for the Rails code reloader: once the main thread flags a consumer code change,
# the next wrap swaps the Consumer constant for a broken version, the way reloading a
# consumer file with a syntax error leaves the class unloadable.
class Reloader
  def self.wrap
    if DT[:changed].size == 1 && DT[:swapped].empty?
      DT[:swapped] << true
      Object.class_eval { remove_const(:Consumer) }
      Object.const_set(:Consumer, ConsumerBroken)
    end

    yield
  end
end

# Stands in for a consumer file that does not load: the constant resolves but building an
# instance raises, the way a SyntaxError raised while the autoloader loads the file would
class ConsumerBroken < Karafka::BaseConsumer
  def self.new(*)
    raise SyntaxError, "syntax error in the reloaded consumer file"
  end
end

# Version of the Consumer class that the reloader swaps in once the broken one is fixed
class ConsumerReloaded < Karafka::BaseConsumer
  def consume
    DT[:versions] << 2
    DT[:offsets] << messages.map(&:offset)
  end
end

setup_karafka(allow_errors: true) do |config|
  config.consumer_persistence = false
  config.internal.processing.worker_job_call_wrapper = Reloader
  config.pause.timeout = 100
  config.pause.max_timeout = 100
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << [event[:type], event[:error].class.to_s]
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:versions] << 1
  end
end

draw_routes(Consumer)

produce(DT.topic, "0")

start_karafka_and_wait_until do
  if DT[:changed].empty? && DT[:versions].size == 1
    DT[:changed] << 1
    produce(DT.topic, "1")
  end

  # Once the consumption error is recorded, fix the class the way a developer fixing the
  # consumer file would
  if DT[:errors].any? { |type, _| type == "consumer.consume.error" } && DT[:fixed].empty?
    DT[:fixed] << true
    Object.class_eval { remove_const(:Consumer) }
    Object.const_set(:Consumer, ConsumerReloaded)
  end

  DT[:offsets].size == 1 && sleep(1) || false
end

assert_equal [1, 2], DT[:versions]
assert_equal [[1]], DT[:offsets]
# The rebuild failure was contained and reported as a consumption error, not a worker crash
assert(DT[:errors].include?(["consumer.consume.error", "SyntaxError"]))
assert_equal 2, fetch_next_offset
