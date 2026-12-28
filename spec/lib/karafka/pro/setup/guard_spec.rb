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
  subject(:guard) { described_class.one }

  let(:monitor) { Karafka::Instrumentation::Monitor.new }
  let(:other_monitor) { Karafka::Instrumentation::Monitor.new }

  # Listener class with a handler for an event the notifications bus registers, because the
  # monitor only subscribes an object to the events it has a handler for
  let(:listener_class) do
    Class.new do
      def on_app_running(_event)
      end
    end
  end

  let(:listener) { listener_class.new }
  let(:other_listener) { listener_class.new }

  # @param monitor [Karafka::Instrumentation::Monitor] monitor to read the listeners of
  # @return [Array] objects subscribed to this monitor
  def subscribed_listeners(monitor)
    monitor.listeners.values.flat_map(&:itself).uniq
  end

  describe ".one" do
    it "expect to return the same object on every call" do
      first = described_class.one

      expect(described_class.one).to be(first)
    end
  end

  describe "#subscribe" do
    it "expect to subscribe the listener built in the block" do
      guard.subscribe(monitor, :step) { listener }

      expect(subscribed_listeners(monitor)).to eq([listener])
    end

    it "expect a second setup to build nothing and to subscribe nothing" do
      builds = 0

      guard.subscribe(monitor, :step) do
        builds += 1
        listener
      end

      guard.subscribe(monitor, :step) do
        builds += 1
        other_listener
      end

      expect(builds).to eq(1)
      expect(subscribed_listeners(monitor)).to eq([listener])
    end

    it "expect a replaced monitor to get its own listener" do
      guard.subscribe(monitor, :step) { listener }
      guard.subscribe(other_monitor, :step) { other_listener }

      expect(subscribed_listeners(monitor)).to eq([listener])
      expect(subscribed_listeners(other_monitor)).to eq([other_listener])
    end

    it "expect a monitor that comes back not to get a second listener" do
      builds = 0

      guard.subscribe(monitor, :step) do
        builds += 1
        listener
      end

      guard.subscribe(other_monitor, :step) do
        builds += 1
        other_listener
      end

      guard.subscribe(monitor, :step) do
        builds += 1
        other_listener
      end

      expect(builds).to eq(2)
      expect(subscribed_listeners(monitor)).to eq([listener])
      expect(subscribed_listeners(other_monitor)).to eq([other_listener])
    end

    it "expect a step that failed to subscribe to try again on a later setup" do
      allow(monitor).to receive(:subscribe).and_raise(StandardError)

      expect { guard.subscribe(monitor, :step) { listener } }.to raise_error(StandardError)

      allow(monitor).to receive(:subscribe).and_call_original
      guard.subscribe(monitor, :step) { other_listener }

      expect(subscribed_listeners(monitor)).to eq([other_listener])
    end
  end

  describe "#unsubscribe" do
    it "expect to remove the listener this step subscribed" do
      guard.subscribe(monitor, :step) { listener }
      guard.unsubscribe(monitor, :step)

      expect(subscribed_listeners(monitor)).to be_empty
    end

    it "expect a later setup to subscribe one listener again" do
      guard.subscribe(monitor, :step) { listener }
      guard.unsubscribe(monitor, :step)
      guard.subscribe(monitor, :step) { other_listener }

      expect(subscribed_listeners(monitor)).to eq([other_listener])
    end

    it "expect to leave a listener this step subscribed to another monitor alone" do
      guard.subscribe(other_monitor, :step) { listener }
      guard.unsubscribe(monitor, :step)

      expect(subscribed_listeners(other_monitor)).to eq([listener])
    end

    it "expect a step subscribed on another monitor to stay recorded for that monitor" do
      guard.subscribe(other_monitor, :step) { listener }
      guard.unsubscribe(monitor, :step)
      guard.unsubscribe(other_monitor, :step)

      expect(subscribed_listeners(other_monitor)).to be_empty
    end

    it "expect to unsubscribe the listener of the given monitor and keep the other monitor's" do
      guard.subscribe(monitor, :step) { listener }
      guard.subscribe(other_monitor, :step) { other_listener }

      guard.unsubscribe(monitor, :step)

      expect(subscribed_listeners(monitor)).to be_empty
      expect(subscribed_listeners(other_monitor)).to eq([other_listener])
    end

    it "expect to do nothing when this step subscribed nothing" do
      guard.unsubscribe(monitor, :step)

      expect(subscribed_listeners(monitor)).to be_empty
    end

    it "expect to leave a listener the user subscribed to the same event alone" do
      guard.subscribe(monitor, :step) { listener }
      user_listener = proc {}
      monitor.subscribe("app.running", &user_listener)

      guard.unsubscribe(monitor, :step)

      expect(subscribed_listeners(monitor)).to eq([user_listener])
    end
  end

  describe "#run" do
    it "expect to run the block once per monitor" do
      runs = 0

      guard.run(monitor, :step) { runs += 1 }
      guard.run(monitor, :step) { runs += 1 }

      expect(runs).to eq(1)
    end

    it "expect a replaced monitor to run the block again" do
      runs = 0

      guard.run(monitor, :step) { runs += 1 }
      guard.run(other_monitor, :step) { runs += 1 }

      expect(runs).to eq(2)
    end

    it "expect a monitor that comes back not to run the block again" do
      runs = 0

      guard.run(monitor, :step) { runs += 1 }
      guard.run(other_monitor, :step) { runs += 1 }
      guard.run(monitor, :step) { runs += 1 }

      expect(runs).to eq(2)
    end

    it "expect a step whose block raised to run again on a later setup" do
      expect { guard.run(monitor, :step) { raise StandardError } }.to raise_error(StandardError)

      runs = 0
      guard.run(monitor, :step) { runs += 1 }

      expect(runs).to eq(1)
    end
  end

  describe "steps of different features on one monitor" do
    it "expect two subscribed steps not to overwrite each other" do
      guard.subscribe(monitor, :step) { listener }
      guard.subscribe(monitor, :other_step) { other_listener }

      expect(subscribed_listeners(monitor)).to eq([listener, other_listener])
    end

    it "expect unsubscribing one subscribed step to leave the other one" do
      guard.subscribe(monitor, :step) { listener }
      guard.subscribe(monitor, :other_step) { other_listener }
      guard.unsubscribe(monitor, :step)

      expect(subscribed_listeners(monitor)).to eq([other_listener])
    end

    it "expect a run step and a subscribed step not to overwrite each other" do
      runs = 0

      guard.run(monitor, :step) { runs += 1 }
      guard.subscribe(monitor, :other_step) { listener }
      guard.run(monitor, :step) { runs += 1 }

      expect(runs).to eq(1)
      expect(subscribed_listeners(monitor)).to eq([listener])
    end
  end
end
