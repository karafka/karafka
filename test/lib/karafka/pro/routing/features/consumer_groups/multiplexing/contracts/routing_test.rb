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
  let(:validation) { described_class.new.validate!(builder) }

  let(:builder) { Karafka::App.config.internal.routing.builder.class.new }
  let(:validation_error) { Karafka::Errors::InvalidConfigurationError }

  after { builder.clear }

  context "when dynamic multiplexing is used with statistics disabled" do
    before do
      Karafka::App.config.kafka.stubs(:[]).with(:"statistics.interval.ms").returns(0)

      sg = stub(
        multiplexing?: true,
        multiplexing: stub(dynamic?: true).responds_like_instance_of(Karafka::Pro::Routing::Features::ConsumerGroups::Multiplexing::Config)
      ).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)

      Karafka::App.stubs(:subscription_groups).returns({ "group" => [sg] })
    end

    it { assert_raises(validation_error) { validation } }
  end

  context "when dynamic multiplexing is used with statistics enabled" do
    before do
      Karafka::App.config.kafka.stubs(:[]).with(:"statistics.interval.ms").returns(5_000)

      sg = stub(
        multiplexing?: true,
        multiplexing: stub(dynamic?: true).responds_like_instance_of(Karafka::Pro::Routing::Features::ConsumerGroups::Multiplexing::Config)
      ).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)

      Karafka::App.stubs(:subscription_groups).returns({ "group" => [sg] })
    end

    it { validation }
  end

  context "when static multiplexing is used with statistics disabled" do
    before do
      Karafka::App.config.kafka.stubs(:[]).with(:"statistics.interval.ms").returns(0)

      sg = stub(
        multiplexing?: true,
        multiplexing: stub(dynamic?: false).responds_like_instance_of(Karafka::Pro::Routing::Features::ConsumerGroups::Multiplexing::Config)
      ).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)

      Karafka::App.stubs(:subscription_groups).returns({ "group" => [sg] })
    end

    it { validation }
  end

  context "when no multiplexing is used with statistics disabled" do
    before do
      Karafka::App.config.kafka.stubs(:[]).with(:"statistics.interval.ms").returns(0)

      sg = stub(multiplexing?: false).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)

      Karafka::App.stubs(:subscription_groups).returns({ "group" => [sg] })
    end

    it { validation }
  end
end
