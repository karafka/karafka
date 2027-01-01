# frozen_string_literal: true

module Karafka
  module Declaratives
    # The main entry point for the declaratives subsystem. Returned by `Karafka::App.declaratives`.
    # Provides the `draw` DSL and programmatic access to topic and group declarations and
    # operations.
    class Builder
      attr_reader :repository

      def initialize
        @repository = Repository.new
        @defaults = ->(_) {}
      end

      # DSL entry point for declaring topics outside of routing blocks.
      #
      # @param block [Proc] block to evaluate in builder context
      #
      # @example
      #   Karafka::App.declaratives.draw do
      #     topic :orders do
      #       partitions 10
      #       replication_factor 3
      #       config 'retention.ms' => 604_800_000
      #     end
      #
      #     consumer_group :orders_app do
      #       config 'consumer.session.timeout.ms' => 60_000
      #     end
      #   end
      def draw(&block)
        instance_eval(&block)
      end

      # Sets default values applied to every topic declared after this call.
      # Defaults are evaluated before the topic block, so topic-specific values override them.
      #
      # @param block [Proc] block evaluated in each topic's context before the topic block
      def defaults(&block)
        @defaults = block
      end

      # Declares a topic with the given name. If a topic with this name was already declared
      # (via routing bridge or a prior draw call), the existing declaration is returned and
      # the block is evaluated on it (allowing additive configuration).
      #
      # @param topic_name [String, Symbol] topic name
      # @param block [Proc] optional block evaluated in the topic's context
      # @return [Karafka::Declaratives::Topic] the declaration
      def topic(topic_name, &block)
        declaration = @repository.find_or_create(topic_name)
        declaration.instance_eval(&@defaults)
        declaration.instance_eval(&block) if block
        declaration
      end

      # Declares a consumer group with the given Kafka `group.id`. Declaring the same group again
      # adds to the existing declaration.
      #
      # @param group_id [String, Symbol] Kafka `group.id`
      # @param block [Proc] optional block evaluated in the group's context
      # @return [Karafka::Declaratives::Group] the declaration
      # @raise [Karafka::Errors::InvalidConfigurationError] when the declaration is invalid or
      #   conflicts with an earlier declaration of the same `group.id`
      def consumer_group(group_id, &block)
        group(group_id, :consumer, &block)
      end

      # Declares a share group with the given Kafka `group.id`. Declaring the same group again
      # adds to the existing declaration.
      #
      # @param group_id [String, Symbol] Kafka `group.id`
      # @param block [Proc] optional block evaluated in the group's context
      # @return [Karafka::Declaratives::Group] the declaration
      # @raise [Karafka::Errors::InvalidConfigurationError] when the declaration is invalid or
      #   conflicts with an earlier declaration of the same `group.id`
      def share_group(group_id, &block)
        group(group_id, :share, &block)
      end

      # @return [Array<Karafka::Declaratives::Group>] all group declarations
      def groups
        @repository.groups
      end

      # Declares group configs on behalf of a routing builder (routing `group_config`)
      #
      # @param source [Karafka::Routing::Builder] routing builder declaring them
      # @param type [Symbol] `:consumer` or `:share`
      # @param group_id [String] Kafka `group.id`
      # @param entries [Array<Hash>] group configs of each routing `group_config` call
      # @return [Karafka::Declaratives::Group] the declaration
      # @raise [Karafka::Errors::InvalidConfigurationError] when the declaration is invalid or
      #   conflicts with an earlier declaration of the same `group.id`
      def bridge_group_configs(source, type, group_id, entries)
        group(group_id, type, source) do
          entries.each { |group_entries| config(group_entries) }
        end
      end

      # Removes the group configs declared by the given source and the groups only it declared
      #
      # @param source [Karafka::Routing::Builder] routing builder that declared them
      def forget_group_configs(source)
        @repository.groups.each do |declaration|
          @repository.delete_group(declaration.name) if declaration.forget(source)
        end
      end

      # @return [Array<Karafka::Declaratives::Topic>] all active topic declarations
      def topics
        @repository.active
      end

      # @param topic_name [String, Symbol] topic name
      # @return [Karafka::Declaratives::Topic, nil] specific topic declaration
      def find_topic(topic_name)
        @repository.find(topic_name)
      end

      private

      # Builds the declaration on a copy and stores it only when it is valid, so a rejected
      # declaration leaves the repository unchanged.
      #
      # @param group_id [String, Symbol] Kafka `group.id`
      # @param type [Symbol] `:consumer` or `:share`
      # @param source [Object] source of the declaration
      # @param block [Proc] optional block evaluated in the group's context
      # @return [Karafka::Declaratives::Group] the declaration
      def group(group_id, type, source = Group::DEFAULT_SOURCE, &block)
        declaration = @repository.find_group(group_id)&.dup || Group.new(group_id, type)
        declaration.declare(type, source)
        declaration.instance_eval(&block) if block

        Contracts::Group.new.validate!(
          declaration.to_h,
          scope: ["declaratives", "groups", declaration.name]
        )

        @repository.store_group(declaration)
      end
    end
  end
end
