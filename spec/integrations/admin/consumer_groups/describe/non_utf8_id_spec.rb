# frozen_string_literal: true

# Karafka::Admin.describe_consumer_groups should raise for a consumer group id that is not valid
# UTF-8 instead of letting librdkafka abort the process, and describe other ids afterwards.

setup_karafka

non_utf8_id = "#{DT.group}-#{"zażółć".encode("ISO-8859-2")}"

begin
  Karafka::Admin.describe_consumer_groups([DT.group, non_utf8_id])
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("group_ids")

group = Karafka::Admin.describe_consumer_groups([DT.group]).first

assert_equal DT.group, group[:group_id]
assert_equal :dead, group[:state]
