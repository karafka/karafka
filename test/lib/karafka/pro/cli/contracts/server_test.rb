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
  let(:contract) { described_class.new }

  let(:subscription_groups) { { 1 => 1 } }
  let(:config) do
    {
      include_consumer_groups: [],
      include_share_groups: [],
      include_subscription_groups: [],
      include_topics: [],
      exclude_consumer_groups: [],
      exclude_share_groups: [],
      exclude_subscription_groups: [],
      exclude_topics: []
    }
  end

  before { Karafka::App.stubs(:subscription_groups).returns(subscription_groups) }

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }
  end

  context "when we want to use consumer groups that are not defined" do
    before { config[:include_consumer_groups] = [rand.to_s] }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when we want to use a consumer groups wildcard pattern that matches nothing yet" do
    before { config[:include_consumer_groups] = ["#{rand}-*"] }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when we want to exclude consumer groups that are not defined" do
    before { config[:exclude_consumer_groups] = [rand.to_s] }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when we want to exclude a consumer groups wildcard pattern that matches nothing yet" do
    before { config[:exclude_consumer_groups] = ["#{rand}-*"] }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when we want to use topics that are not defined" do
    before { config[:include_topics] = [rand.to_s] }

    it { refute_predicate contract.call(config), :success? }

    context "when we have pattern matching defined" do
      before do
        Karafka::App.routes.pattern(/test/) do
          consumer Class.new(Karafka::BaseConsumer)
        end
      end

      it { assert_predicate contract.call(config), :success? }
    end
  end

  context "when we want to use a topics wildcard pattern that matches nothing yet" do
    before { config[:include_topics] = ["#{rand}-*"] }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when we want to exclude topics that are not defined" do
    before { config[:exclude_topics] = [rand.to_s] }

    it { refute_predicate contract.call(config), :success? }

    context "when we have pattern matching defined" do
      before do
        Karafka::App.routes.pattern(/test/) do
          consumer Class.new(Karafka::BaseConsumer)
        end
      end

      it { assert_predicate contract.call(config), :success? }
    end
  end

  context "when we want to exclude a topics wildcard pattern that matches nothing yet" do
    before { config[:exclude_topics] = ["#{rand}-*"] }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when we want to use subscription groups that are not defined" do
    before { config[:include_subscription_groups] = [rand.to_s] }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when we want to use a subscription groups wildcard pattern that matches nothing yet" do
    before { config[:include_subscription_groups] = ["#{rand}-*"] }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when we want to exclude subscription groups that are not defined" do
    before { config[:exclude_subscription_groups] = [rand.to_s] }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when we want to exclude a subscription groups wildcard pattern matching nothing yet" do
    before { config[:exclude_subscription_groups] = ["#{rand}-*"] }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when nothing to listen on" do
    let(:subscription_groups) { {} }

    it { refute_predicate contract.call(config), :success? }
  end
end
