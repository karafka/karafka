# frozen_string_literal: true

# A watermark query that librdkafka fails with `destroy_broker` (the broker handle was dropped
# mid-request, e.g. the only reachable broker died during a cluster outage and librdkafka started a
# re-bootstrap) is retried by the connection proxy, so `Admin.read_topic` succeeds instead of failing
# at once.

setup_karafka

# librdkafka raises `destroy_broker` only when a broker handle dies mid-request, a race a spec cannot
# force by killing a broker. Raise it once at the rdkafka boundary, where librdkafka would: the
# proxy's retry is what lets the read succeed.
module FailingWatermarkQuery
  def query_watermark_offsets(*args)
    if DT[:failed].empty?
      DT[:failed] << true

      # -137 is librdkafka's `_DESTROY_BROKER`; no named constant exists for it
      raise Rdkafka::RdkafkaError.new(-137)
    end

    super
  end
end

Rdkafka::Consumer.prepend(FailingWatermarkQuery)

Karafka::Admin.create_topic(DT.topic, 1, 1)

produce(DT.topic, '"ok"')

messages = Karafka::Admin.read_topic(DT.topic, 0, 1)

assert_equal 1, DT[:failed].size
assert_equal 1, messages.size
assert_equal "ok", messages.first.payload
