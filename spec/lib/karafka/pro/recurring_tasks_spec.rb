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

RSpec.describe_current do
  context "when trying to define invalid schema" do
    it "expect to fail" do
      expect do
        described_class.define do
          schedule(id: '#$%^&*(', cron: "* * * * *")
        end
      end.to raise_error(Karafka::Errors::InvalidConfigurationError)
    end
  end

  describe "#post_setup" do
    let(:original_logging) { Karafka::App.config.recurring_tasks.logging }
    let(:original_monitor) { Karafka::App.config.monitor }
    let(:fresh_monitor) { Karafka::Instrumentation::Monitor.new }

    before do
      # Read the values before this hook changes them, so `after` can restore them.
      original_logging
      original_monitor
      # The one-time setup memo is process-wide state and survives the per-example
      # notifications bus clear, so each example gets a monitor the memo has never seen.
      Karafka::App.config.monitor = fresh_monitor
      Karafka.refresh!
    end

    after do
      Karafka::App.config.recurring_tasks.logging = original_logging
      Karafka::App.config.monitor = original_monitor
      Karafka.refresh!
      Karafka.monitor.notifications_bus.clear
    end

    # @return [Array] this feature's listeners subscribed to the given event on the monitor
    def subscribed_listeners(event)
      listeners = Karafka.monitor.listeners[event]
      return [] unless listeners

      listeners.select { |listener| listener.is_a?(Karafka::Pro::RecurringTasks::Listener) }
    end

    context "when logging is disabled" do
      before { Karafka::App.config.recurring_tasks.logging = false }

      it "expect not to subscribe the executions listener" do
        described_class.post_setup(Karafka::App.config)

        expect(Karafka.monitor.listeners["recurring_tasks.task.executed"]).to be_empty
      end
    end

    context "when logging is enabled" do
      before { Karafka::App.config.recurring_tasks.logging = true }

      it "expect to subscribe one executions listener on a single setup" do
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
        expect(subscribed_listeners("error.occurred").size).to eq(1)
      end

      it "expect not to subscribe a second executions listener on a second setup" do
        described_class.post_setup(Karafka::App.config)
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
        expect(subscribed_listeners("error.occurred").size).to eq(1)
      end
    end

    context "when logging is disabled and then enabled on a later setup" do
      it "expect to subscribe one executions listener once logging is on" do
        Karafka::App.config.recurring_tasks.logging = false
        described_class.post_setup(Karafka::App.config)

        Karafka::App.config.recurring_tasks.logging = true
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
      end
    end

    context "when logging is enabled and then disabled on a later setup" do
      it "expect to unsubscribe the listener subscribed by the first setup" do
        Karafka::App.config.recurring_tasks.logging = true
        described_class.post_setup(Karafka::App.config)

        Karafka::App.config.recurring_tasks.logging = false
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed")).to be_empty
        expect(subscribed_listeners("error.occurred")).to be_empty
      end
    end

    context "when logging is disabled and then enabled again on a later setup" do
      it "expect to subscribe one executions listener, not keep the first and add a second" do
        Karafka::App.config.recurring_tasks.logging = true
        described_class.post_setup(Karafka::App.config)

        Karafka::App.config.recurring_tasks.logging = false
        described_class.post_setup(Karafka::App.config)

        Karafka::App.config.recurring_tasks.logging = true
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
        expect(subscribed_listeners("error.occurred").size).to eq(1)
      end
    end

    context "when a user listener is subscribed to the executions event across a logging off" do
      it "expect the user listener to survive logging going off and on" do
        Karafka::App.config.recurring_tasks.logging = true
        described_class.post_setup(Karafka::App.config)

        user_listener = proc {}
        Karafka.monitor.subscribe("recurring_tasks.task.executed", &user_listener)

        Karafka::App.config.recurring_tasks.logging = false
        described_class.post_setup(Karafka::App.config)

        # The off setup must remove only our listener, not what the user subscribed
        expect(Karafka.monitor.listeners["recurring_tasks.task.executed"]).to include(user_listener)

        Karafka::App.config.recurring_tasks.logging = true
        described_class.post_setup(Karafka::App.config)

        # A second register_event on the on setup would have dropped the user listener
        expect(Karafka.monitor.listeners["recurring_tasks.task.executed"]).to include(user_listener)
        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
      end
    end

    context "when logging is off in every setup and a user listener is on the executions event" do
      it "expect the user listener to survive a second setup" do
        Karafka::App.config.recurring_tasks.logging = false
        described_class.post_setup(Karafka::App.config)

        user_listener = proc {}
        Karafka.monitor.subscribe("recurring_tasks.task.executed", &user_listener)

        # A second register_event on this setup would reset the event's listeners and
        # drop the user's one
        described_class.post_setup(Karafka::App.config)

        expect(Karafka.monitor.listeners["recurring_tasks.task.executed"]).to include(user_listener)
      end
    end

    context "when a non-listener subscriber is already on the executions event" do
      it "expect to still subscribe one executions listener when logging turns on" do
        Karafka::App.config.recurring_tasks.logging = false
        described_class.post_setup(Karafka::App.config)

        Karafka.monitor.subscribe("recurring_tasks.task.executed") { nil }

        Karafka::App.config.recurring_tasks.logging = true
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
      end
    end

    context "when a setup raises before subscribing" do
      before { Karafka::App.config.recurring_tasks.logging = true }

      it "expect a later setup to subscribe one executions listener" do
        allow(described_class).to receive(:schedule).and_raise(StandardError)
        expect { described_class.post_setup(Karafka::App.config) }.to raise_error(StandardError)

        allow(described_class).to receive(:schedule).and_call_original
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
      end
    end

    context "when the subscription itself raises" do
      before { Karafka::App.config.recurring_tasks.logging = true }

      it "expect a later setup to subscribe one executions listener" do
        allow(fresh_monitor).to receive(:subscribe).and_raise(StandardError)
        expect { described_class.post_setup(Karafka::App.config) }.to raise_error(StandardError)

        allow(fresh_monitor).to receive(:subscribe).and_call_original
        described_class.post_setup(Karafka::App.config)

        expect(subscribed_listeners("recurring_tasks.task.executed").size).to eq(1)
      end
    end

    context "when the monitor is replaced between setups" do
      let(:new_monitor) { Karafka::Instrumentation::Monitor.new }

      before { Karafka::App.config.recurring_tasks.logging = true }

      it "expect to subscribe the executions listener to the new monitor" do
        described_class.post_setup(Karafka::App.config)

        Karafka::App.config.monitor = new_monitor
        Karafka.refresh!

        described_class.post_setup(Karafka::App.config)

        listeners = new_monitor.listeners["recurring_tasks.task.executed"]
        expect(
          listeners.count { |listener| listener.is_a?(Karafka::Pro::RecurringTasks::Listener) }
        ).to eq(1)
      end
    end
  end
end
