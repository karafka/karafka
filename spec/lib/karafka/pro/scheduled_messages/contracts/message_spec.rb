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
  subject(:contract) { described_class.new }

  let(:consumer_class) { Class.new(Karafka::BaseConsumer) }
  let(:share_consumer_class) { Class.new(Karafka::ShareConsumer) }

  let(:message) do
    {
      key: "message_key",
      topic: "proxy_topic",
      headers: {
        "schedule_schema_version" => "1.0",
        "schedule_target_epoch" => (Time.now.to_i + 60).to_s,
        "schedule_source_type" => "schedule",
        "schedule_target_topic" => "valid_topic"
      }
    }
  end

  before do
    Karafka::App.config.internal.routing.builder.draw do
      scheduled_messages(:proxy_topic)
    end
  end

  context "when message is valid" do
    it { expect(contract.call(message)).to be_success }
  end

  context "when key is empty" do
    before { message[:key] = "" }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when key is not a string" do
    before { message[:key] = 12_345 }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when headers do not include all expected keys" do
    before { message[:headers].delete("schedule_schema_version") }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when headers do not include the target topic" do
    before { message[:headers].delete("schedule_target_topic") }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when headers do not include the target epoch" do
    before { message[:headers].delete("schedule_target_epoch") }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when it is a cancel message with only the cancel headers" do
    before do
      message[:headers] = {
        "schedule_schema_version" => "1.0",
        "schedule_source_type" => "cancel"
      }
    end

    it { expect(contract.call(message)).to be_success }
  end

  context "when headers is not a hash" do
    before { message[:headers] = "not a hash" }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when schedule_target_epoch is in the past" do
    before { message[:headers]["schedule_target_epoch"] = (Time.now.to_i - 20).to_s }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when schedule_target_epoch is exactly 10 seconds in the past" do
    before { message[:headers]["schedule_target_epoch"] = (Time.now.to_i - 10).to_s }

    it { expect(contract.call(message)).to be_success }
  end

  context "when schedule_target_epoch is within the allowed grace period" do
    before { message[:headers]["schedule_target_epoch"] = (Time.now.to_i - 5).to_s }

    it { expect(contract.call(message)).to be_success }
  end

  context "when schedule_target_epoch is in the future" do
    before { message[:headers]["schedule_target_epoch"] = (Time.now.to_i + 60).to_s }

    it { expect(contract.call(message)).to be_success }
  end

  context "when schedule_target_epoch is a milliseconds value mistaken for seconds" do
    before { message[:headers]["schedule_target_epoch"] = (Time.now.to_i * 1_000).to_s }

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when schedule_target_epoch is implausibly far in the future" do
    before do
      too_far = Time.now.to_i + described_class.const_get(:MAX_FUTURE_INTERVAL) + 60
      message[:headers]["schedule_target_epoch"] = too_far.to_s
    end

    it { expect(contract.call(message)).not_to be_success }
  end

  context "when schedule_target_epoch is far in the future but within the allowed bound" do
    before do
      within = Time.now.to_i + described_class.const_get(:MAX_FUTURE_INTERVAL) - 60
      message[:headers]["schedule_target_epoch"] = within.to_s
    end

    it { expect(contract.call(message)).to be_success }
  end

  context "when routing also has a share group drawn after the scheduled messages group" do
    before do
      sclass = share_consumer_class

      Karafka::App.config.internal.routing.builder.draw do
        share_group("share_group") do
          topic(:shared_topic) { consumer sclass }
        end
      end
    end

    it { expect(contract.call(message)).to be_success }
  end

  context "when routing also has a share group drawn before the scheduled messages group" do
    before do
      sclass = share_consumer_class

      Karafka::App.routes.clear

      Karafka::App.config.internal.routing.builder.draw do
        share_group("share_group") do
          topic(:shared_topic) { consumer sclass }
        end

        scheduled_messages(:proxy_topic)
      end
    end

    it { expect(contract.call(message)).to be_success }
  end

  context "when a regular consumer group is drawn before the scheduled messages group" do
    before do
      cclass = consumer_class

      Karafka::App.routes.clear

      Karafka::App.config.internal.routing.builder.draw do
        consumer_group("plain_group") do
          topic(:plain_topic) { consumer cclass }
        end

        scheduled_messages(:proxy_topic)
      end
    end

    it { expect(contract.call(message)).to be_success }
  end

  context "when the message topic is a regular consumer-group topic" do
    before do
      cclass = consumer_class

      Karafka::App.config.internal.routing.builder.draw do
        consumer_group("plain_group") do
          topic(:plain_topic) { consumer cclass }
        end
      end

      message[:topic] = "plain_topic"
    end

    it "fails with the envelope topic validation error" do
      result = contract.call(message)

      expect(result).not_to be_success
      expect(result.errors[:topic])
        .to eq("the envelope topic is not a scheduled messages topic")
    end
  end

  context "when the message topic is a share group topic" do
    before do
      sclass = share_consumer_class

      Karafka::App.config.internal.routing.builder.draw do
        share_group("share_group") do
          topic(:shared_topic) { consumer sclass }
        end
      end

      message[:topic] = "shared_topic"
    end

    it "fails with the envelope topic validation error" do
      result = contract.call(message)

      expect(result).not_to be_success
      expect(result.errors[:topic])
        .to eq("the envelope topic is not a scheduled messages topic")
    end
  end

  context "when the message topic is a states topic" do
    before { message[:topic] = "proxy_topic_states" }

    it "fails with the states topic validation error" do
      result = contract.call(message)

      expect(result).not_to be_success
      expect(result.errors[:topic])
        .to eq("the envelope topic must be the messages topic, not the states topic")
    end
  end

  context "when the message topic is a messages topic Symbol" do
    before { message[:topic] = :proxy_topic }

    it { expect(contract.call(message)).to be_success }
  end

  context "when the message topic is a states topic Symbol" do
    before { message[:topic] = :proxy_topic_states }

    it "fails with the states topic validation error" do
      result = contract.call(message)

      expect(result).not_to be_success
      expect(result.errors[:topic])
        .to eq("the envelope topic must be the messages topic, not the states topic")
    end
  end

  context "when the cancel message topic is a states topic" do
    before do
      message[:topic] = "proxy_topic_states"
      message[:headers] = {
        "schedule_schema_version" => "1.0",
        "schedule_source_type" => "cancel"
      }
    end

    it "fails with the states topic validation error" do
      result = contract.call(message)

      expect(result).not_to be_success
      expect(result.errors[:topic])
        .to eq("the envelope topic must be the messages topic, not the states topic")
    end
  end

  context "when the messages topic name itself resembles a states topic name" do
    before do
      Karafka::App.routes.clear

      Karafka::App.config.internal.routing.builder.draw do
        scheduled_messages(:proxy_topic_states)
      end

      message[:topic] = "proxy_topic_states"
    end

    it { expect(contract.call(message)).to be_success }
  end

  context "when there are multiple scheduled messages flows" do
    before do
      Karafka::App.routes.clear

      Karafka::App.config.internal.routing.builder.draw do
        scheduled_messages(:proxy_topic)
        scheduled_messages(:second_topic)
      end
    end

    it "accepts the messages topic of the second flow" do
      message[:topic] = "second_topic"

      expect(contract.call(message)).to be_success
    end

    it "refuses the states topic of the second flow" do
      message[:topic] = "second_topic_states"
      result = contract.call(message)

      expect(result).not_to be_success
      expect(result.errors[:topic])
        .to eq("the envelope topic must be the messages topic, not the states topic")
    end
  end

  context "when a custom states postfix is configured" do
    let(:original_states_postfix) { Karafka::App.config.scheduled_messages.states_postfix }

    before do
      original_states_postfix

      Karafka::App.routes.clear
      Karafka::App.config.scheduled_messages.states_postfix = "_custom"

      Karafka::App.config.internal.routing.builder.draw do
        scheduled_messages(:proxy_topic)
      end
    end

    after { Karafka::App.config.scheduled_messages.states_postfix = original_states_postfix }

    it "accepts the messages topic" do
      expect(contract.call(message)).to be_success
    end

    it "refuses the states topic built with the custom postfix" do
      message[:topic] = "proxy_topic_custom"
      result = contract.call(message)

      expect(result).not_to be_success
      expect(result.errors[:topic])
        .to eq("the envelope topic must be the messages topic, not the states topic")
    end
  end
end
