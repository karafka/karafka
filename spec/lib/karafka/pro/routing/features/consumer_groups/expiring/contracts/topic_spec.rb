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
  subject(:check) { described_class.new.call(config) }

  let(:config) do
    {
      name: "events",
      expiring: {
        active: true,
        ttl: 5,
        dispatch_to: nil
      }
    }
  end

  context "when config is valid" do
    it { expect(check).to be_success }
  end

  context "when active flag is not boolean" do
    before { config[:expiring][:active] = rand }

    it { expect(check).not_to be_success }
  end

  context "when ttl is zero" do
    before { config[:expiring][:ttl] = rand }

    it { expect(check).not_to be_success }
  end

  context "when ttl is exactly zero" do
    before { config[:expiring][:ttl] = 0 }

    it { expect(check).not_to be_success }

    it "reports a positive integer requirement" do
      expect(check.errors[:"expiring.ttl"]).to eq("needs to be a positive integer")
    end
  end

  context "when ttl is not an integer" do
    before { config[:expiring][:ttl] = "test" }

    it { expect(check).not_to be_success }
  end

  context "when dispatch_to is a valid topic name" do
    before { config[:expiring][:dispatch_to] = "late_events" }

    it { expect(check).to be_success }
  end

  context "when dispatch_to is not a string" do
    before { config[:expiring][:dispatch_to] = :late_events }

    it { expect(check).not_to be_success }

    it "reports a format requirement" do
      expect(check.errors[:"expiring.dispatch_to"])
        .to eq("needs to be nil or a string with a Kafka accepted format")
    end
  end

  context "when dispatch_to is not a valid topic name" do
    before { config[:expiring][:dispatch_to] = "late events" }

    it { expect(check).not_to be_success }
  end

  context "when dispatch_to is the same as the topic name" do
    before { config[:expiring][:dispatch_to] = "events" }

    it { expect(check).not_to be_success }

    it "reports a loop" do
      expect(check.errors[:"expiring.dispatch_to"]).to eq("cannot be the same as the topic name")
    end
  end

  context "when dispatch_to is set without a ttl" do
    before do
      config[:expiring][:active] = false
      config[:expiring][:ttl] = nil
      config[:expiring][:dispatch_to] = "late_events"
    end

    it { expect(check).not_to be_success }

    it "reports a missing ttl" do
      expect(check.errors[:"expiring.dispatch_to"]).to eq("needs a ttl to be set")
    end
  end

  context "when expiring is not active and dispatch_to is not set" do
    before do
      config[:expiring][:active] = false
      config[:expiring][:ttl] = nil
    end

    it { expect(check).to be_success }
  end
end
