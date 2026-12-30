# frozen_string_literal: true

# A config value set on a group should have the `:group_config` source and should not be marked
# as default

setup_karafka

CONFIG = "consumer.session.timeout.ms"
VALUE = "50000"

resource = Karafka::Admin::Configs::Resource.new(type: :group, name: DT.group)
resource.set(CONFIG, VALUE)
Karafka::Admin::Configs.alter(resource)

config = nil
reached = false

# A group config change reaches the describe result with a delay that a loaded broker can make
# long; wait past it and fail here so the assertions below never run on stale values.
600.times do
  described = Karafka::Admin::Configs::Resource.new(type: :group, name: DT.group)
  config = Karafka::Admin::Configs.describe(described).first.configs.find do |group_config|
    group_config.name == CONFIG
  end

  reached = config.value == VALUE
  break if reached

  sleep(0.1)
end

assert reached, "timed out waiting for #{CONFIG} to reach #{VALUE}"

assert_equal VALUE, config.value
assert_equal :group_config, config.source
assert !config.default?
