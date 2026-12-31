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

  let(:config) do
    {
      recurring_tasks: {
        consumer_class: consumer_class,
        deserializer: Class.new,
        group_id: "valid_group_id",
        logging: true,
        interval: 5_000,
        topics: {
          schedules: {
            name: "valid_schedule_topic"
          },
          logs: {
            name: "valid_log_topic"
          }
        }
      }
    }
  end

  let(:consumer_class) { Class.new(Karafka::BaseConsumer) }
  let(:recurring_tasks) { config[:recurring_tasks] }

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }
  end

  context "when consumer_class is not a subclass of Karafka::BaseConsumer" do
    before { recurring_tasks[:consumer_class] = Class.new }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when group_id does not match the required format" do
    before { recurring_tasks[:group_id] = "invalid group id" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when interval is less than 1000 milliseconds" do
    before { recurring_tasks[:interval] = 999 }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when interval is not an integer" do
    before { recurring_tasks[:interval] = "not an integer" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when deserializer is nil" do
    before { recurring_tasks[:deserializer] = nil }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when logging is nil" do
    before { recurring_tasks[:logging] = nil }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when schedules topic does not match the required format" do
    before { recurring_tasks[:topics][:schedules][:name] = "invalid schedule topic" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when logs topic does not match the required format" do
    before { recurring_tasks[:topics][:logs][:name] = "invalid log topic" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when schedules topic is longer than 249 characters" do
    before { recurring_tasks[:topics][:schedules][:name] = "a" * 250 }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when logs topic is a double dot" do
    before { recurring_tasks[:topics][:logs][:name] = ".." }

    it { refute_predicate contract.call(config), :success? }
  end
end
