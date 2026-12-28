# frozen_string_literal: true

module Karafka
  module Declaratives
    # Represents a single declarative topic definition - what a topic should look like on the
    # broker. This is a standalone object, independent of routing concepts like consumers or
    # subscription groups.
    class Topic
      attr_reader :name, :details
      attr_writer :active, :partitions, :replication_factor, :details, :bootstrap_servers

      # @param topic_name [String, Symbol] topic name
      def initialize(topic_name)
        @name = topic_name.to_s
        @active = true
        @partitions = 1
        @replication_factor = 1
        @details = {}
        @bootstrap_servers = nil
      end

      # Self-accessor kept so CLI commands can uniformly call `topic.declaratives.partitions` on
      # a declaration regardless of where it originated.
      #
      # @return [Karafka::Declaratives::Topic] self
      def declaratives
        self
      end

      # Gets or sets the active flag.
      #
      # The active flag lets a declared topic opt out of being managed by the `karafka topics`
      # commands (create/migrate/align/etc.) while still being present in the declaratives
      # repository. Declaring `topic(name) { active false }` keeps the definition around (e.g. for
      # documentation or partial management) without acting on it.
      #
      # @param value [Symbol, Boolean] when :not_set returns current value, otherwise sets it
      # @return [Boolean] active state
      def active(value = :not_set)
        if value == :not_set
          @active
        else
          @active = value
        end
      end

      # @return [Boolean] is this topic actively managed via declaratives
      def active?
        @active
      end

      # Gets or sets the partition count
      # @param value [Symbol, Integer] when :not_set returns current value, otherwise sets it
      # @return [Integer] partition count
      def partitions(value = :not_set)
        if value == :not_set
          @partitions
        else
          @partitions = value
        end
      end

      # Gets or sets the replication factor
      # @param value [Symbol, Integer] when :not_set returns current value, otherwise sets it
      # @return [Integer] replication factor
      def replication_factor(value = :not_set)
        if value == :not_set
          @replication_factor
        else
          @replication_factor = value
        end
      end

      # Gets or sets the bootstrap servers of the Kafka cluster this topic belongs to.
      # nil means the default cluster. The `karafka topics` commands skip topics of other clusters.
      # @param value [Symbol, String, nil] when :not_set returns current value, otherwise sets it
      # @return [String, nil] bootstrap servers
      def bootstrap_servers(value = :not_set)
        if value == :not_set
          @bootstrap_servers
        else
          @bootstrap_servers = value
        end
      end

      # Merges Kafka topic configuration entries into the details hash
      # @param entries [Hash] topic config entries like 'retention.ms' => 604_800_000
      def config(entries = {})
        @details.merge!(entries.transform_keys(&:to_sym))
      end

      # @return [Hash] hash representation of the declaration
      def to_h
        {
          active: @active,
          partitions: @partitions,
          replication_factor: @replication_factor,
          details: @details,
          bootstrap_servers: @bootstrap_servers
        }
      end
    end
  end
end
