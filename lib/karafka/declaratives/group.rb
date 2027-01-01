# frozen_string_literal: true

module Karafka
  module Declaratives
    # Represents a single declarative Kafka group definition (a consumer group or a share group):
    # the group configs it should have on the broker. Keyed by the Kafka `group.id`.
    #
    # Group configs are kept per source (the standalone DSL or a routing builder), so the configs
    # of one source can be removed without touching the others.
    class Group
      # Source of declarations made with the standalone DSL
      DEFAULT_SOURCE = :declaratives

      attr_reader :name, :type, :conflicts

      # Bootstrap servers for the Kafka cluster this group belongs to.
      # Set by the routing bridge from the routing subscription group's kafka config.
      # Groups declared via the standalone DSL leave this nil (treated as default cluster).
      attr_accessor :bootstrap_servers

      # @param group_id [String, Symbol] Kafka `group.id`
      # @param type [Symbol] `:consumer` or `:share`
      def initialize(group_id, type)
        @name = group_id.to_s
        @type = type
        # Sources are compared by identity: a routing builder is an Array changing its contents
        @sources = {}.compare_by_identity
        @source = DEFAULT_SOURCE
        @conflicts = []
        @bootstrap_servers = nil
      end

      # @param source [Group] group to copy
      def initialize_copy(source)
        super
        @sources = @sources.to_h { |source, entries| [source, entries.dup] }.compare_by_identity
        @conflicts = @conflicts.dup
      end

      # Records a declaration of this group as the given type. A declaration with another type
      # than the first one is a conflict. Configs given after it belong to the given source.
      #
      # @param type [Symbol] `:consumer` or `:share`
      # @param source [Object] source of the declaration
      def declare(type, source = DEFAULT_SOURCE)
        @conflicts << :type unless type == @type
        @source = source
        @sources[source] ||= {}
      end

      # Merges group config entries into the details of the current source. A config declared
      # again (by any source) with another value is a conflict and the first value is kept.
      #
      # @param entries [Hash] group config entries like 'consumer.session.timeout.ms' => 60_000
      def config(entries = {})
        current = details
        own = (@sources[@source] ||= {})

        entries.each do |name, value|
          name = name.to_sym

          if current.key?(name) && current[name].to_s != value.to_s
            @conflicts << name
          else
            current[name] = value
            own[name] = value
          end
        end
      end

      # Removes the configs of the given source. Bootstrap servers come from routing, so they are
      # reset once only the standalone DSL declares this group.
      #
      # @param source [Object] source of the declarations to remove
      # @return [Boolean] true when no source declares this group anymore
      def forget(source)
        @sources.delete(source)
        @bootstrap_servers = nil if @sources.size == 1 && @sources.key?(DEFAULT_SOURCE)
        @sources.empty?
      end

      # @return [Hash] group configs of all the sources
      def details
        @sources.each_value.with_object({}) do |entries, details|
          entries.each { |name, value| details[name] = value unless details.key?(name) }
        end
      end

      # @return [Hash] hash representation used for validation
      def to_h
        {
          name: @name,
          type: @type,
          details: details,
          conflicts: @conflicts
        }
      end
    end
  end
end
