# frozen_string_literal: true

module Karafka
  class Cli
    class Groups < Cli::Base
      # Base class for all the declarative groups related operations
      class Base
        include Helpers::Colorize
        include Supervision
        include Helpers::ConfigImporter.new(
          kafka_config: %i[kafka]
        )

        # Kafka below 4.0 rejects describing GROUP resources with this error
        UNSUPPORTED_ERROR_CODE = :invalid_request

        # Error of a config change the broker would not accept (unknown name, value out of bounds)
        INVALID_ERROR_CODE = :invalid_config

        private_constant :UNSUPPORTED_ERROR_CODE, :INVALID_ERROR_CODE

        # @param delete_undeclared [Boolean] should group configs set on the cluster that are not
        #   declared be deleted
        def initialize(delete_undeclared: false)
          @delete_undeclared = delete_undeclared
        end

        private

        # @return [Array<Karafka::Declaratives::Group>] declarative groups of the default cluster
        # @note Groups with bootstrap servers that differ from the default kafka config are
        #   considered to belong to a different cluster and are excluded.
        def declarative_groups
          default_servers = kafka_config[:"bootstrap.servers"]

          App.declaratives.groups.reject do |group|
            group.bootstrap_servers && group.bootstrap_servers != default_servers
          end
        end

        # @param groups [Array<Karafka::Declaratives::Group>] declarative groups
        # @return [Hash{Karafka::Declaratives::Group => Array<Hash>}] groups with their config
        #   changes. Each change has the config `name`, its current value (`from`), the declared
        #   value (`to`, `nil` when it is deleted) and whether it is set on the group (`set`).
        # @raise [Karafka::Errors::CommandValidationError] when we could not read the groups
        #   configuration from the cluster
        def build_changes(groups)
          resources = groups.map do |group|
            Admin::Configs::Resource.new(type: :group, name: group.name)
          end

          described = describe(resources).to_h { |resource| [resource.name, resource] }

          groups.each_with_object({}) do |group, changes|
            configs = described
              .fetch(group.name)
              .configs
              .to_h { |config| [config.name, config] }

            details = group.details
            group_changes = []

            details.each do |name, value|
              config = configs[name.to_s]
              set = config&.source == :group_config
              from = config&.value
              to = value.to_s

              next if set && from == to

              group_changes << { name: name.to_s, from: from, to: to, set: set }
            end

            if @delete_undeclared
              configs.each_value do |config|
                next unless config.source == :group_config
                next if details.key?(config.name.to_sym)

                group_changes << { name: config.name, from: config.value, to: nil, set: true }
              end
            end

            changes[group] = group_changes unless group_changes.empty?
          end
        end

        # @param changes [Hash{Karafka::Declaratives::Group => Array<Hash>}] groups changes
        # @return [Hash{Karafka::Declaratives::Group => String}] groups with the reason why the
        #   broker would not accept their changes
        # @raise [Karafka::Errors::CommandValidationError] when the broker refused to validate
        #   the changes for another reason (e.g. not allowed to alter the group configs)
        # @note All changes are validated in one request. Only when it fails, each group is
        #   validated on its own (over one admin client), as the broker error does not name the
        #   invalid group.
        def find_invalid(changes)
          return {} if changes.empty?

          Admin::Configs.alter(*build_resources(changes), validate_only: true)

          {}
        rescue Rdkafka::RdkafkaError => e
          raise_failed("Validating consumer groups and share groups configuration", e) unless
            e.code == INVALID_ERROR_CODE

          Admin.with_admin do |admin|
            configs = Admin::Configs.new(external_client: admin)

            changes.each_with_object({}) do |(group, group_changes), invalid|
              configs.alter(build_resource(group, group_changes), validate_only: true)
            rescue Rdkafka::RdkafkaError => e
              raise_failed("Validating #{label(group)} configuration", e) unless
                e.code == INVALID_ERROR_CODE

              invalid[group] = e.message
            end
          end
        end

        # @param changes [Hash{Karafka::Declaratives::Group => Array<Hash>}] groups changes
        # @return [Array<Karafka::Admin::Configs::Resource>] groups resources with the changes
        #   operations
        def build_resources(changes)
          changes.map { |group, group_changes| build_resource(group, group_changes) }
        end

        # @param group [Karafka::Declaratives::Group] declarative group
        # @param group_changes [Array<Hash>] group config changes
        # @return [Karafka::Admin::Configs::Resource] group resource with the changes operations
        def build_resource(group, group_changes)
          resource = Admin::Configs::Resource.new(type: :group, name: group.name)

          group_changes.each do |change|
            if change[:to]
              resource.set(change[:name], change[:to])
            else
              resource.delete(change[:name])
            end
          end

          resource
        end

        # @param group [Karafka::Declaratives::Group] declarative group
        # @return [String] group kind with its name
        def label(group)
          "#{group.type} group #{group.name}"
        end

        # @param resources [Array<Karafka::Admin::Configs::Resource>] groups resources
        # @return [Array<Karafka::Admin::Configs::Resource>] groups resources with their configs
        # @raise [Karafka::Errors::CommandValidationError] when we could not read the groups
        #   configuration, also when the cluster is older than Kafka 4.0
        def describe(resources)
          Admin::Configs.describe(resources)
        rescue Rdkafka::RdkafkaError => e
          raise_failed("Describing consumer groups and share groups configuration", e) unless
            e.code == UNSUPPORTED_ERROR_CODE

          puts "#{red("Failed")} because group configs need Kafka 4.0+."

          raise Errors::CommandValidationError, cause: e
        end
      end
    end
  end
end
