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
  it { expect(described_class).to be < Karafka::Pro::Routing::Features::Base }

  describe "#post_setup" do
    after { Karafka.monitor.notifications_bus.clear }

    # @return [Array] offset metadata listeners subscribed to the client lifecycle event
    def subscribed_listeners
      listeners = Karafka.monitor.listeners["connection.listener.before_fetch_loop"]
      return [] unless listeners

      listeners.select do |listener|
        listener.is_a?(Karafka::Pro::Processing::ConsumerGroups::OffsetMetadata::Listener)
      end
    end

    context "when a second setup runs before the app is running" do
      before do
        described_class.post_setup(Karafka::App.config)
        described_class.post_setup(Karafka::App.config)
        Karafka.monitor.instrument("app.running")
      end

      # The second setup adds a second app.running handler, so app.running subscribes a second
      # listener. Both listeners only call Fetcher.register and Fetcher.clear, which keep the
      # same state for the same client and subscription group, so the duplication has no
      # observable effect and is left as is.
      it "expect to subscribe one offset metadata listener per setup" do
        expect(subscribed_listeners.size).to eq(2)
      end
    end
  end
end
