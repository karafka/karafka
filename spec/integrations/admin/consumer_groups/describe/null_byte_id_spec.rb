# frozen_string_literal: true

# Karafka::Admin.describe_consumer_groups should raise for a consumer group id with a null byte
# (also one encoded as UTF-16LE) instead of describing it forever, and describe other ids
# afterwards.

setup_karafka

[
  "#{DT.group}-other\0x",
  DT.group.encode("UTF-16LE")
].each do |null_byte_id|
  describing = Thread.new do
    Karafka::Admin.describe_consumer_groups([DT.group, null_byte_id])
  rescue Karafka::Errors::InvalidConfigurationError => e
    e
  end

  exit(1) unless describing.join(30)

  assert describing.value.message.include?("group_ids")
end

group = Karafka::Admin.describe_consumer_groups([DT.group]).first

assert_equal DT.group, group[:group_id]
assert_equal :dead, group[:state]
