# frozen_string_literal: true

module Karafka
  module Declaratives
    # Represents a single declarative Kafka group definition (a consumer group or a share group):
    # the group configs it should have on the broker. Keyed by the Kafka `group.id`.
    class Group
      attr_reader :name, :type, :details, :conflicts

      # Bootstrap servers for the Kafka cluster this group belongs to.
      # Set by the routing bridge from the routing subscription group's kafka config.
      # Groups declared via the standalone DSL leave this nil (treated as default cluster).
      attr_accessor :bootstrap_servers

      # @param group_id [String, Symbol] Kafka `group.id`
      # @param type [Symbol] `:consumer` or `:share`
      def initialize(group_id, type)
        @name = group_id.to_s
        @type = type
        @details = {}
        @conflicts = []
        @bootstrap_servers = nil
      end

      # Records a declaration of this group as the given type. A declaration with another type
      # than the first one is a conflict.
      #
      # @param type [Symbol] `:consumer` or `:share`
      def declare(type)
        @conflicts << :type unless type == @type
      end

      # Merges group config entries into the details hash. A config declared again with another
      # value is a conflict and the first value is kept.
      #
      # @param entries [Hash] group config entries like 'consumer.session.timeout.ms' => 60_000
      def config(entries = {})
        entries.each do |name, value|
          name = name.to_sym

          if @details.key?(name)
            @conflicts << name unless @details[name].to_s == value.to_s
          else
            @details[name] = value
          end
        end
      end

      # @return [Hash] hash representation used for validation
      def to_h
        {
          name: @name,
          type: @type,
          details: @details,
          conflicts: @conflicts
        }
      end
    end
  end
end
