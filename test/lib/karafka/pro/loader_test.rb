# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

describe_current do
  let(:loader) { described_class }

  before do
    # We do not want to load extensions as they would leak into other specs
    loader.stubs(:load_routing_extensions)
  end

  context "when we are loading active_job pro compoments" do
    let(:aj_defaults) { Karafka::App.config.internal.active_job.deep_dup.tap(&:configure) }
    let(:aj_config) { Karafka::App.config.internal.active_job }

    let(:original_handlers) { Karafka::App.config.internal.connection.rebalance_handlers }

    before do
      aj_defaults
      original_handlers
    end

    after do
      Karafka::App.config.internal.connection.rebalance_handlers = original_handlers

      aj_defaults.to_h.each do |key, value|
        Karafka::App.config.internal.active_job.public_send("#{key}=", value)
      end
    end

    context "when we run pre_setup_all loader" do
      before do
        Karafka::Pro::Routing::Features::ConsumerGroups::VirtualPartitions.stubs(:activate)
        Karafka::Pro::Routing::Features::ConsumerGroups::LongRunningJob.stubs(:activate)

        loader.pre_setup_all(Karafka::App.config)
      end

      it "expect to change active job components into pro" do
        assert_kind_of Karafka::Pro::ActiveJob::Dispatcher, aj_config.dispatcher
        assert_kind_of Karafka::Pro::ActiveJob::Contracts::JobOptions, aj_config.job_options_contract
      end

      it "expect to add the performance tracker to the rebalance handlers once" do
        loader.pre_setup_all(Karafka::App.config)

        tracker = Karafka::Pro::Instrumentation::PerformanceTracker.instance
        handlers = Karafka::App.config.internal.connection.rebalance_handlers

        assert_equal 1, handlers.count(tracker)
        assert_includes handlers, Karafka::Instrumentation::AssignmentsTracker.instance
      end
    end
  end

  describe "#post_setup_all" do
    let(:original_handlers) { Karafka::App.config.internal.connection.rebalance_handlers }
    let(:original_monitor) { Karafka::App.config.monitor }
    let(:original_interval) do
      Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval
    end
    let(:fresh_monitor) { Karafka::Instrumentation::Monitor.new }

    before do
      # Read the values before this hook changes them, so `after` can restore them.
      original_monitor
      original_interval
      original_handlers
      # The one-time setup memo is process-wide state and survives the per-example
      # notifications bus clear, so each example gets a monitor the memo has never seen.
      Karafka::App.config.monitor = fresh_monitor
      Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 1_000
      Karafka.refresh!
    end

    after do
      Karafka::App.config.internal.connection.rebalance_handlers = original_handlers
      Karafka::App.config.monitor = original_monitor
      Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = original_interval
      Karafka.refresh!
      Karafka.monitor.notifications_bus.clear
    end

    # @return [Array] lag-compensation refreshers that get the rebalances directly
    def handling_refreshers
      (Karafka::App.config.internal.connection.rebalance_handlers - original_handlers).select do |handler|
        handler.is_a?(Karafka::Pro::Instrumentation::ConsumerGroups::LagCompensation::Refresher)
      end
    end

    # @return [Array] lag-compensation refreshers subscribed on the monitor
    def subscribed_refreshers
      listeners = Karafka.monitor.listeners.values.flat_map(&:itself).uniq
      listeners.select do |listener|
        listener.is_a?(Karafka::Pro::Instrumentation::ConsumerGroups::LagCompensation::Refresher)
      end
    end

    context "when the lag compensation interval is enabled" do
      it "expect to subscribe one refresher on a single setup" do
        loader.post_setup_all(Karafka::App.config)

        assert_equal 1, subscribed_refreshers.size
      end

      it "expect the subscribed refresher to be the only one handling rebalances directly" do
        loader.post_setup_all(Karafka::App.config)
        loader.post_setup_all(Karafka::App.config)

        assert_equal subscribed_refreshers, handling_refreshers
      end

      it "expect to keep all the other rebalance handlers" do
        loader.post_setup_all(Karafka::App.config)

        refute_empty original_handlers
        assert_empty original_handlers - Karafka::App.config.internal.connection.rebalance_handlers
      end

      it "expect not to subscribe a second refresher on a second setup" do
        loader.post_setup_all(Karafka::App.config)
        loader.post_setup_all(Karafka::App.config)

        assert_equal 1, subscribed_refreshers.size
      end
    end

    context "when the lag compensation interval is disabled" do
      before do
        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 0
      end

      it "expect not to subscribe a refresher" do
        loader.post_setup_all(Karafka::App.config)

        assert_empty subscribed_refreshers
        assert_empty handling_refreshers
      end
    end

    context "when a later setup disables the lag compensation interval" do
      it "expect to unsubscribe the refresher subscribed by the first setup" do
        loader.post_setup_all(Karafka::App.config)

        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 0
        loader.post_setup_all(Karafka::App.config)

        assert_empty subscribed_refreshers
      end

      context "when there is already refreshed data" do
        let(:registry) do
          Karafka::Pro::Instrumentation::ConsumerGroups::LagCompensation::Registry.instance
        end
        let(:subscription_group) { build(:routing_subscription_group) }
        let(:topic_name) { subscription_group.topics.first.name }
        let(:client_name) { SecureRandom.hex(6) }
        let(:client) do
          stub(name: client_name).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
        end
        let(:rebalance_callback) do
          Karafka::Instrumentation::Callbacks::ConsumerGroups::Rebalance.new(
            subscription_group,
            client_name,
            Karafka::App.config.internal.connection.rebalance_handlers
          )
        end
        let(:tpl) do
          Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic(topic_name, [1]) }
        end

        after { registry.evict(client_name) }

        it "expect a later revocation to drop it" do
          loader.post_setup_all(Karafka::App.config)

          Karafka.monitor.instrument(
            "client.pause",
            caller: client,
            subscription_group: subscription_group,
            topic: topic_name,
            partition: 1
          )
          registry.update(client_name, { topic_name => { 1 => 95 } })

          Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 0
          loader.post_setup_all(Karafka::App.config)

          assert_equal({ topic_name => { 1 => 95 } }, registry.fetch(client_name))

          rebalance_callback.on_partitions_revoked(tpl)

          assert_nil registry.fetch(client_name)
        end
      end
    end

    context "when a later setup enables the lag compensation interval" do
      it "expect to subscribe one refresher once the interval is on" do
        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 0
        loader.post_setup_all(Karafka::App.config)

        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 1_000
        loader.post_setup_all(Karafka::App.config)

        assert_equal 1, subscribed_refreshers.size
      end
    end

    context "when a later setup re-enables the lag compensation interval after disabling it" do
      it "expect to subscribe one refresher, not keep the first one and add a second" do
        loader.post_setup_all(Karafka::App.config)

        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 0
        loader.post_setup_all(Karafka::App.config)

        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 1_000
        loader.post_setup_all(Karafka::App.config)

        assert_equal 1, subscribed_refreshers.size
      end
    end

    context "when the monitor is replaced between setups" do
      let(:new_monitor) { Karafka::Instrumentation::Monitor.new }

      it "expect to subscribe the refresher to the new monitor" do
        loader.post_setup_all(Karafka::App.config)

        Karafka::App.config.monitor = new_monitor
        Karafka.refresh!
        loader.post_setup_all(Karafka::App.config)

        assert_equal 1, subscribed_refreshers.size
      end
    end

    context "when the refresher subscription raises" do
      let(:original_logging) { Karafka::App.config.recurring_tasks.logging }

      before do
        original_logging
        # With the recurring tasks listener off, the refresher is the only subscription made
        # here, so the raise lands on it.
        Karafka::App.config.recurring_tasks.logging = false
        fresh_monitor.define_singleton_method(:subscribe) { |*| raise StandardError }
      end

      after { Karafka::App.config.recurring_tasks.logging = original_logging }

      it "expect a later setup to subscribe one refresher" do
        assert_raises(StandardError) { loader.post_setup_all(Karafka::App.config) }

        fresh_monitor.singleton_class.remove_method(:subscribe)
        loader.post_setup_all(Karafka::App.config)

        assert_equal 1, subscribed_refreshers.size
      end
    end
  end
end
