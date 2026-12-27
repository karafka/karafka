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
  subject(:reporter) { described_class.new }

  let(:events) { [] }

  let(:consumer_class) { Class.new(Karafka::BaseConsumer) }

  let(:share_consumer_class) { Class.new(Karafka::ShareConsumer) }

  before do
    Karafka.monitor.subscribe("routing.pattern.incompatible") { |event| events << event }
  end

  context "when a pattern of a classic protocol group uses syntax it reads differently" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("classic_group") do
          pattern(/bad-\d/) { consumer cclass }
        end
      end
    end

    it "expect to report it with the classic protocol" do
      reporter.call

      expect(events.size).to eq(1)
      expect(events.first[:protocol]).to eq(:classic)
      expect(events.first[:findings]).to eq([{ syntax: '\d', suggestion: "[0-9]" }])
    end

    it "expect to report the pattern and its group" do
      reporter.call

      expect(events.first[:pattern].regexp).to eq(/bad-\d/)
      expect(events.first[:subscription_group].group.name).to eq("classic_group")
    end
  end

  context "when a pattern of a consumer protocol group uses syntax it reads differently" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("consumer_group") do
          pattern(/bad-\Z/) do
            consumer cclass
            kafka("group.protocol": "consumer", inherit: true)
          end
        end
      end
    end

    it "expect to report it with the consumer protocol" do
      reporter.call

      expect(events.size).to eq(1)
      expect(events.first[:protocol]).to eq(:consumer)
      expect(events.first[:findings]).to eq([{ syntax: '\Z', suggestion: "$" }])
    end
  end

  context "when a consumer protocol group writes its protocol in upper case" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("upper_group") do
          pattern(/bad-\Z/) do
            consumer cclass
            kafka("group.protocol": "CONSUMER", inherit: true)
          end
        end
      end
    end

    it "expect to report it with the consumer protocol" do
      reporter.call

      expect(events.size).to eq(1)
      expect(events.first[:protocol]).to eq(:consumer)
    end
  end

  context "when a pattern already discovered a topic next to its matcher" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("discovered_group") do
          pattern(/bad-\d/) { consumer cclass }
        end
      end
    end

    it "expect to report the pattern once" do
      _group, subscription_groups = Karafka::App.subscription_groups.first
      subscription_group = subscription_groups.first
      subscription_group.topics.find("bad-1")

      reporter.call

      expect(events.size).to eq(1)
      expect(events.first[:pattern].regexp).to eq(/bad-\d/)
    end
  end

  context "when a pattern uses syntax both engines read the way Ruby does" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("safe_group") do
          pattern(/safe-[0-9]/) { consumer cclass }
        end
      end
    end

    it "expect not to report it" do
      reporter.call

      expect(events).to be_empty
    end
  end

  context "when a pattern is not active" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("inactive_group") do
          pattern(/bad-\d/) do
            active(false)
            consumer cclass
          end
        end
      end
    end

    it "expect not to report it" do
      reporter.call

      expect(events).to be_empty
    end
  end

  context "when a group holds a regular topic and a pattern" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("mixed_group") do
          topic(:plain) { consumer cclass }

          pattern(/bad-\d/) { consumer cclass }
        end
      end
    end

    it "expect to report only the pattern" do
      reporter.call

      expect(events.size).to eq(1)
      expect(events.first[:pattern].regexp).to eq(/bad-\d/)
    end
  end

  context "when the routes hold only a share group" do
    before do
      sclass = share_consumer_class

      Karafka::App.routes.draw do
        share_group("share_only") do
          topic(:plain) { consumer sclass }
        end
      end
    end

    it "expect not to report anything" do
      reporter.call

      expect(events).to be_empty
    end
  end

  context "when a share group is drawn before a consumer group with a pattern" do
    before do
      cclass = consumer_class
      sclass = share_consumer_class

      Karafka::App.routes.draw do
        share_group("share_first") do
          topic(:plain) { consumer sclass }
        end

        consumer_group("patterned_group") do
          pattern(/bad-\d/) { consumer cclass }
        end
      end
    end

    it "expect to report only the pattern of the consumer group" do
      reporter.call

      expect(events.size).to eq(1)
      expect(events.first[:pattern].regexp).to eq(/bad-\d/)
      expect(events.first[:subscription_group].group.name).to eq("patterned_group")
    end
  end

  context "when two subscription groups use the same pattern syntax" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("one") do
          pattern(/bad-\d/) { consumer cclass }
        end

        consumer_group("two") do
          pattern(/bad-\d/) { consumer cclass }
        end
      end
    end

    it "expect to report each of them" do
      reporter.call

      expect(events.size).to eq(2)
      expect(events.map { |event| event[:subscription_group].group.name }).to eq(%w[one two])
    end
  end

  context "when two subscription groups hold the same pattern topic" do
    before do
      cclass = consumer_class

      Karafka::App.routes.draw do
        consumer_group("dup_group") do
          pattern(/bad-\d/) { consumer cclass }
        end
      end
    end

    it "expect to report the pattern once" do
      group, subscription_groups = Karafka::App.subscription_groups.first
      subscription_group = subscription_groups.first
      topic = subscription_group.topics.to_a.find(&:patterns?)
      # A second subscription group holding the very same topic
      extra = Karafka::Routing::SubscriptionGroup.new(
        99,
        Karafka::Routing::Topics.new([topic])
      )

      allow(Karafka::App)
        .to receive(:subscription_groups)
        .and_return({ group => [subscription_group, extra] })

      reporter.call

      expect(events.size).to eq(1)
    end
  end

  context "when no routes were drawn" do
    it "expect not to report anything" do
      reporter.call

      expect(events).to be_empty
    end
  end
end
