# frozen_string_literal: true

module Karafka
  module Declaratives
    # Holds all topic and group declarations. Single source of truth for "what topics and groups
    # have been declared." Both the new DSL and the routing bridge populate this repository.
    class Repository
      def initialize
        @topics = {}
        @groups = {}
      end

      # Finds an existing declaration or creates a new one for the given topic name
      # @param topic_name [String, Symbol] topic name
      # @return [Karafka::Declaratives::Topic] the declaration
      def find_or_create(topic_name)
        @topics[topic_name.to_s] ||= Topic.new(topic_name)
      end

      # @return [Array<Karafka::Declaratives::Topic>] all topic declarations where active? is true
      def active
        @topics.values.select(&:active?)
      end

      # @param topic_name [String, Symbol] topic name
      # @return [Karafka::Declaratives::Topic, nil] the declaration or nil
      def find(topic_name)
        @topics[topic_name.to_s]
      end

      # Iterates over all topic declarations
      # @param block [Proc] block to yield each topic to
      def each(&block)
        @topics.each_value(&block)
      end

      # @return [Integer] number of topic declarations
      def size
        @topics.size
      end

      # @return [Boolean] are there any topic declarations
      def empty?
        @topics.empty?
      end

      # @param group_id [String, Symbol] Kafka `group.id`
      # @return [Karafka::Declaratives::Group, nil] the group declaration or nil
      def find_group(group_id)
        @groups[group_id.to_s]
      end

      # Stores the group declaration, replacing an earlier one of the same `group.id`
      # @param group [Karafka::Declaratives::Group] the declaration
      def store_group(group)
        @groups[group.name] = group
      end

      # @param group_id [String, Symbol] Kafka `group.id`
      def delete_group(group_id)
        @groups.delete(group_id.to_s)
      end

      # @return [Array<Karafka::Declaratives::Group>] all group declarations
      def groups
        @groups.values
      end

      # Removes all declarations
      def clear
        @topics.clear
        @groups.clear
      end
    end
  end
end
