# frozen_string_literal: true

module Karafka
  class Admin
    module Contracts
      # Constraints that a set of admin resources must satisfy
      #
      # Its present rule is that no resource (same type and name) is given more than once.
      # librdkafka has no duplicate check in DescribeConfigs and rejects a repeated resource in
      # IncrementalAlterConfigs only with a generic error, so we validate it here instead.
      class ResourcesConstraints < Karafka::Contracts::Base
        configure do |config|
          config.error_messages = YAML.safe_load_file(
            File.join(Karafka.gem_root, "config", "locales", "errors.yml")
          ).fetch("en").fetch("validations").fetch("admin").fetch("resources_constraints")
        end

        required(:resources) { |val| val.is_a?(Array) }

        # Two resources are the same when their types match and their names reach librdkafka as the
        # same bytes, so we compare names as binary. The same name under two types (topic `"1"` and
        # broker `"1"`) stays valid.
        virtual do |data, errors|
          next unless errors.empty?

          resources = data.fetch(:resources)
          counts = resources.map { |type, name| [type, name.to_s.b] }.tally
          duplicate = resources.find { |type, name| counts[[type, name.to_s.b]] > 1 }

          next unless duplicate

          type, name = duplicate

          [[%i[resources], "#{type} #{name.inspect} given more than once"]]
        end
      end
    end
  end
end
