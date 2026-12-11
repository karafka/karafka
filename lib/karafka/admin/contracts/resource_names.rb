# frozen_string_literal: true

module Karafka
  class Admin
    module Contracts
      # Contract for resource names passed to the configs and ACLs admin APIs
      class ResourceNames < Karafka::Contracts::Base
        configure do |config|
          config.error_messages = YAML.safe_load_file(
            File.join(Karafka.gem_root, "config", "locales", "errors.yml")
          ).fetch("en").fetch("validations").fetch("admin").fetch("resource_names")
        end

        # librdkafka gets names as C strings, so it cuts a name at its first null byte and acts
        # on another resource
        required(:resource_names) do |val|
          val.is_a?(Array) && val.none? { |resource_name| resource_name.to_s.b.include?("\0") }
        end
      end
    end
  end
end
