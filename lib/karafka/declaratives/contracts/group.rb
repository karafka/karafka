# frozen_string_literal: true

module Karafka
  module Declaratives
    module Contracts
      # Validates declarative group configuration
      class Group < Karafka::Contracts::Base
        # Group configs Kafka accepts per group type. Kafka adds group configs in new releases,
        # so this map is updated with each Kafka release.
        CONFIG_NAMES = {
          consumer: %w[
            consumer.assignment.interval.ms
            consumer.heartbeat.interval.ms
            consumer.session.timeout.ms
          ].freeze,
          share: %w[
            share.assignment.interval.ms
            share.auto.offset.reset
            share.delivery.count.limit
            share.heartbeat.interval.ms
            share.isolation.level
            share.partition.max.record.locks
            share.record.lock.duration.ms
            share.renew.acknowledge.enable
            share.session.timeout.ms
          ].freeze
        }.freeze

        # Kafka Streams group configs are not supported
        STREAMS_PREFIX = "streams."

        private_constant :CONFIG_NAMES, :STREAMS_PREFIX

        configure do |config|
          config.error_messages = YAML.safe_load_file(
            File.join(Karafka.gem_root, "config", "locales", "errors.yml")
          ).fetch("en").fetch("validations").fetch("declaratives").fetch("group")
        end

        required(:name) { |val| val.is_a?(String) && Karafka::Contracts::KAFKA_IDS_REGEXP.match?(val) }
        required(:type) { |val| CONFIG_NAMES.key?(val) }
        required(:details) { |val| val.is_a?(Hash) && val.keys.all?(Symbol) }
        required(:conflicts) { |val| val.is_a?(Array) }

        virtual do |data, errors|
          next unless errors.empty?

          names = CONFIG_NAMES.fetch(data[:type])

          data[:details].keys.filter_map do |name|
            if name.start_with?(STREAMS_PREFIX)
              [[:details, name], :streams_not_supported]
            elsif !names.include?(name.to_s)
              [[:details, name], :not_supported]
            end
          end
        end

        virtual do |data, errors|
          next unless errors.empty?

          data[:conflicts].uniq.map do |name|
            (name == :type) ? [[:type], :conflict] : [[:details, name], :conflict]
          end
        end
      end
    end
  end
end
