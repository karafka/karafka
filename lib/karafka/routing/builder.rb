# frozen_string_literal: true

module Karafka
  module Routing
    # Builder used as a DSL layer for building consumers and telling them which topics to consume
    #
    # @note We lock the access just in case this is used in patterns. The locks here do not have
    #   any impact on routing usage unless being expanded, so no race conditions risks.
    #
    # @example Build a simple (most common) route
    #   consumers do
    #     topic :new_videos do
    #       consumer NewVideosConsumer
    #     end
    #   end
    class Builder < Array
      include Helpers::ConfigImporter.new(
        default_group_id: %i[group_id]
      )

      # Empty default per-topic config
      EMPTY_DEFAULTS = ->(_) {}.freeze

      private_constant :EMPTY_DEFAULTS

      # Initializes the routing builder with empty routes
      def initialize
        @mutex = Mutex.new
        @draws = []
        @defaults = EMPTY_DEFAULTS
        super
      end

      # Used to draw routes for Karafka
      # @param block [Proc] block we will evaluate within the builder context
      # @yield Evaluates provided block in a builder context so we can describe routes
      # @raise [Karafka::Errors::InvalidConfigurationError] raised when configuration
      #   doesn't match with the config contract
      # @note After it is done drawing it will store and validate all the routes to make sure that
      #   they are correct and that there are no topic/group duplications (this is forbidden)
      # @example
      #   draw do
      #     topic :xyz do
      #     end
      #   end
      def draw(&block)
        @mutex.synchronize do
          @draws << block

          instance_eval(&block)

          # Ensures high-level routing details consistency
          # Contains checks that require knowledge about all the consumer groups to operate
          Contracts::Routing.new.validate!(
            map(&:to_h),
            scope: %w[routes]
          )

          App.declaratives.forget_group_configs(self)

          each do |group|
            # Validate group settings. Contracts mirror the routing namespaces: consumer groups use
            # `ConsumerGroups::Contracts::{Group,Topic}`, share groups `ShareGroups::Contracts::*`,
            # so their (different) feature flow can be validated independently.
            contracts = group.share_group? ? ShareGroups::Contracts : ConsumerGroups::Contracts
            group_contract = contracts::Group
            topic_contract = contracts::Topic

            group_contract.new.validate!(
              group.to_h,
              scope: ["routes", group.name]
            )

            # and then its topics settings
            group.topics.each do |topic|
              topic_contract.new.validate!(
                topic.to_h,
                scope: ["routes", group.name, topic.name]
              )
            end

            # Initialize subscription groups after all the routing is done
            group.subscription_groups

            declare_group_configs(group)
          end
        end
      end

      # Clear out the drawn routes.
      alias_method :array_clear, :clear
      private :array_clear

      # Clear routes and draw them again with the given block. Helpful for testing purposes.
      def redraw(&)
        @mutex.synchronize do
          @draws.clear
          array_clear
        end
        draw(&)
      end

      # @return [Array<Karafka::Routing::ConsumerGroups::Group>] only active consumer groups that
      #   we want to use. Since Karafka supports multi-process setup, we need to be able
      #   to pick only those consumer groups that should be active in our given process context
      def active
        select(&:active?)
      end

      # @return [Array<Karafka::Routing::ConsumerGroups::Group>] all defined consumer groups.
      #   Type-filtered view allowing for chaining like `Karafka::App.routes.consumer_groups`.
      def consumer_groups
        select(&:consumer_group?)
      end

      # @return [Array<Karafka::Routing::ShareGroups::Group>] all defined share groups (KIP-932).
      #   Type-filtered view allowing for chaining like `Karafka::App.routes.share_groups`.
      def share_groups
        select(&:share_group?)
      end

      # Clears the builder and the draws memory
      def clear
        @mutex.synchronize do
          @defaults = EMPTY_DEFAULTS
          @draws.clear
          array_clear
          App.declaratives.forget_group_configs(self)
        end
      end

      # @param block [Proc] block with defaults evaluated per consumer-group topic
      # @return [Proc] defaults that should be evaluated per consumer-group topic
      # @note Defaults apply to consumer-group topics only. Share-group topics do not get them.
      def defaults(&block)
        return @defaults unless block

        if @mutex.owned?
          @defaults = block
        else
          @mutex.synchronize do
            @defaults = block
          end
        end
      end

      private

      # Declares the group configs of a routing group for each Kafka `group.id` its subscription
      # groups use, as a topic `kafka` setting can change the `group.id`
      #
      # @param group [Karafka::Routing::Groups::Base] routing group
      def declare_group_configs(group)
        return if group.group_configs.empty?

        type = group.share_group? ? :share : :consumer

        group.subscription_groups.each do |subscription_group|
          declaration = nil

          group.group_configs.each do |entries|
            declaration = App.declaratives.bridge_group_configs(
              self, type, subscription_group.group_id, entries
            )
          end

          declaration.bootstrap_servers ||= subscription_group.kafka[:"bootstrap.servers"]
        end
      end

      # Builds and saves given consumer group
      # @param group_id [String, Symbol] name for consumer group
      def consumer_group(group_id, &)
        group = consumer_groups.find { |existing| existing.name == group_id.to_s }

        if group
          Proxy.new(group, &).target
        else
          group = ConsumerGroups::Group.new(group_id.to_s)
          self << Proxy.new(group, &).target
        end
      end

      # Builds and saves given share group (KIP-932 / Queues for Kafka)
      #
      # @param group_id [String, Symbol] name for the share group
      #
      # @note Share groups can be *described* in the routing today, but running them is not yet
      #   supported. The server raises when it detects a share group at boot until the share-group
      #   runtime lands. See the KIP-932 roadmap.
      def share_group(group_id, &)
        group = share_groups.find { |existing| existing.name == group_id.to_s }

        if group
          Proxy.new(group, &).target
        else
          group = ShareGroups::Group.new(group_id.to_s)
          self << Proxy.new(group, &).target
        end
      end

      # Handles the simple routing case where we create one consumer group and allow for further
      # subscription group customization
      # @param subscription_group_name [String, Symbol] subscription group id. When not provided,
      #   a random uuid will be used
      # @param block [Proc] further topics definitions
      def subscription_group(subscription_group_name = SubscriptionGroup.id, **nil, &block)
        consumer_group(default_group_id) do
          target.public_send(:subscription_group=, subscription_group_name.to_s, &block)
        end
      end

      # @param topic_name [String, Symbol] name of a topic from which we want to consumer
      # @param block [Proc] proc we want to evaluate in the topic context
      def topic(topic_name, &block)
        consumer_group(default_group_id) do
          topic(topic_name, &block)
        end
      end
    end
  end
end
