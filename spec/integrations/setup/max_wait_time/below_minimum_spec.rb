# frozen_string_literal: true

# A root `max_wait_time` below 10 should fail setup with the same message routing uses.

message = nil

begin
  setup_karafka do |config|
    config.max_wait_time = 9
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  message = e.message
end

assert message.to_s.include?("needs to be an integer bigger or equal to 10"), message
