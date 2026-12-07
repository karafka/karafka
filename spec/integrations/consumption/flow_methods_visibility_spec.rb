# frozen_string_literal: true

# Consumer flow methods (pause, resume, seek, revoked?, retrying?, attempt, retry_after_pause)
# work from within the consumer but are not callable on it from the outside

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumers] << self
    DT[:attempts] << attempt
    DT[:retrying] << retrying?
    DT[:revoked] << revoked?

    pause(:consecutive, 100)
    resume
  end
end

draw_routes(Consumer)

produce(DT.topic, "")

start_karafka_and_wait_until do
  DT.key?(:consumers)
end

consumer = DT[:consumers].first

%i[pause resume seek revoked? retrying? attempt retry_after_pause].each do |method_name|
  assert_equal false, consumer.respond_to?(method_name)
  assert_equal true, consumer.respond_to?(method_name, true)
end

failed = false

begin
  consumer.pause(0)
rescue NoMethodError
  failed = true
end

assert failed
assert_equal 1, DT[:attempts].first
assert_equal false, DT[:retrying].first
assert_equal false, DT[:revoked].first
