# frozen_string_literal: true

# Karafka::Admin::Configs.describe should raise for a group resource name with a null byte
# instead of describing the group named by the part before it.

setup_karafka

resource = Karafka::Admin::Configs::Resource.new(type: :group, name: "#{DT.group}\0x")

begin
  Karafka::Admin::Configs.describe(resource)
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("resource_names")
