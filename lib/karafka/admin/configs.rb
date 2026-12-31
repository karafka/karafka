# frozen_string_literal: true

module Karafka
  class Admin
    # Namespace for admin operations related to configuration management
    #
    # At the moment Karafka supports configuration management for brokers, topics and groups (e.g.
    # consumer groups)
    #
    # You can describe configuration as well as alter it.
    #
    # Altering is done in the incremental way.
    class Configs < Admin
      class << self
        # @param resources [Resource, Array<Resource>] single resource or list of resources
        #   to fetch configuration from Kafka
        # @see #describe
        def describe(*resources)
          new.describe(*resources)
        end

        # @param resources [Resource, Array<Resource>] single resource or list of resources
        #   with accumulated alteration operations to apply
        # @param validate_only [Boolean] when true, the broker only validates the alterations
        # @see #alter
        def alter(*resources, validate_only: false)
          new.alter(*resources, validate_only: validate_only)
        end
      end

      # Fetches given resources configurations from Kafka
      #
      # @param resources [Resource, Array<Resource>] single resource we want to describe or
      #   list of resources we are interested in. It is useful to provide multiple resources
      #   when you need data from multiple topics, etc. Karafka will make one query for all the
      #   data instead of doing one per topic.
      #
      # @return [Array<Resource>] array with resources containing their configuration details
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when a resource name has a null byte or when
      #   the same resource (type and name) is given more than once
      #
      # @note Even if you request one resource, result will always be an array with resources
      #
      # @example Describe topic named "example" and print its config
      #   resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: 'example')
      #   results = Karafka::Admin::Configs.describe(resource)
      #   results.first.configs.each do |config|
      #     puts "#{config.name} - #{config.value}"
      #   end
      def describe(*resources)
        operate_on_resources(
          :describe_configs,
          resources
        )
      end

      # Alters given resources based on the alteration operations accumulated in the provided
      # resources
      #
      # @param resources [Resource, Array<Resource>] single resource we want to alter or
      #   list of resources.
      # @param validate_only [Boolean] when true, the broker only validates the alterations (value
      #   bounds included) and applies nothing. Requires karafka-rdkafka `>= 0.32.4`.
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when a resource name has a null byte or when
      #   the same resource (type and name) is given more than once
      #
      # @note This operation is not transactional and can work only partially if some config
      #   options are not valid. Always make sure, your alterations are correct.
      #
      # @note We call it `#alter` despite using the Kafka incremental alter API because the
      #   regular alter is deprecated.
      #
      # @example Alter the `delete.retention.ms` and set it to 8640001
      #   resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: 'example')
      #   resource.set('delete.retention.ms', '8640001')
      #   Karafka::Admin::Configs.alter(resource)
      def alter(*resources, validate_only: false)
        operate_on_resources(
          :incremental_alter_configs,
          resources,
          validate_only: validate_only
        )
      end

      private

      # @param action [Symbol] runs given action via Rdkafka Admin
      # @param resources [Array<Resource>] resources on which we want to operate
      # @param options [Hash] extra options of the action
      # @option options [Boolean] :validate_only when altering, only validates the alterations
      def operate_on_resources(action, resources, **options)
        resources = Array(resources).flatten

        validate_resource_names!(resources.map(&:name))
        validate_resources!(resources)

        result = with_admin_wait do |admin|
          admin.public_send(
            action,
            resources.map(&:to_native_hash),
            **options
          )
        end

        result.resources.map do |rd_kafka_resource|
          # Create back a resource
          resource = Resource.new(
            name: rd_kafka_resource.name,
            type: rd_kafka_resource.type
          )

          rd_kafka_resource.configs.each do |rd_kafka_config|
            resource.configs << Config.from_rd_kafka(rd_kafka_config)
          end

          resource.configs.sort_by!(&:name)
          resource.configs.freeze

          resource
        end
      end

      # Yields admin instance, allows to run Configs operations and awaits on the final result
      # Makes sure that admin is closed afterwards.
      def with_admin_wait
        with_admin do |admin|
          yield(admin).wait(max_wait_timeout_ms: self.class.max_wait_time)
        end
      end

      # @param resource_names [Array<String>] resource names to validate
      # @raise [Karafka::Errors::InvalidArgumentError] when any of the names has a null byte
      def validate_resource_names!(resource_names)
        Contracts::ResourceNames.new.validate!(
          { resource_names: resource_names },
          Errors::InvalidArgumentError
        )
      end

      # @param resources [Array<Resource>] resources to validate
      # @raise [Karafka::Errors::InvalidArgumentError] when the same resource (type and name) is
      #   given more than once
      def validate_resources!(resources)
        Contracts::ResourcesConstraints.new.validate!(
          { resources: resources.map { |resource| [resource.type, resource.name] } },
          Errors::InvalidArgumentError
        )
      end
    end
  end
end
