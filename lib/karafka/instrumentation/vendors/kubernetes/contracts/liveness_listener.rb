# frozen_string_literal: true

module Karafka
  module Instrumentation
    module Vendors
      module Kubernetes
        # Contracts namespace for the Kubernetes listeners validation logic
        module Contracts
          # Contract for validating the liveness listener statistics staleness option
          class LivenessListener < Karafka::Contracts::Base
            configure do |config|
              config.error_messages = YAML.safe_load_file(
                File.join(Karafka.gem_root, "config", "locales", "errors.yml")
              ).fetch("en").fetch("validations").fetch("kubernetes").fetch("liveness_listener")
            end

            required(:statistics_ttl) do |val|
              val == false || (val.is_a?(Integer) && val.positive?)
            end
          end
        end
      end
    end
  end
end
