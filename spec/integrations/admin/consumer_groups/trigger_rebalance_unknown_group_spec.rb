# frozen_string_literal: true

# Karafka::Admin.trigger_rebalance should raise InvalidArgumentError for a consumer group that is
# not in the routing, instead of trying to rebalance a group it does not know.

setup_karafka

class NoopConsumer < Karafka::BaseConsumer
  def consume
  end
end

draw_routes do
  topic DT.topic do
    consumer NoopConsumer
  end
end

begin
  Karafka::Admin.trigger_rebalance(SecureRandom.uuid)
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].is_a?(Karafka::Errors::InvalidArgumentError)
assert DT[:error].message.include?("not found in routing")
