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
  let(:expand) { described_class.new.call(topics) }

  context "when trying to expand on a non-existing topic" do
    let(:topics) { "it-topic-#{SecureRandom.uuid}" }

    it { assert_raises(Karafka::Errors::TopicNotFoundError) { expand } }
  end

  context "when expanding on a full name" do
    let(:topics) { generate_topic_name }

    before { Karafka::Admin.create_topic(topics, 2, 1) }

    it { assert_equal({ topics => { 0 => 0, 1 => 0 } }, expand) }
  end

  context "when expanding on full names" do
    let(:topics) { [generate_topic_name, generate_topic_name] }

    before { topics.each { |topic| Karafka::Admin.create_topic(topic, 2, 1) } }

    it "expect to expand them all" do
      assert_equal({
        topics[0] => { 0 => 0, 1 => 0 },
        topics[1] => { 0 => 0, 1 => 0 }
      }, expand)
    end
  end

  context "when expanding on a full topic with given offset" do
    let(:topics) { { generate_topic_name => 100 } }

    before { Karafka::Admin.create_topic(topics.keys.first, 2, 1) }

    it { assert_equal({ topics.keys.first => { 0 => 100, 1 => 100 } }, expand) }
  end

  # The negative offset lookup is left for integrations due to its nature

  context "when expanding on partitions with exact offsets" do
    let(:topics) { { "topic1" => { 0 => 5, 5 => 10 } } }

    it { assert_equal({ "topic1" => topics["topic1"] }, expand) }
  end

  context "when expanding on a full topic with a time" do
    # Minitest reserves `time`
    let(:iterator_time) { Time.now }
    let(:topics) { { generate_topic_name => iterator_time } }

    before { Karafka::Admin.create_topic(topics.keys.first, 2, 1) }

    it { assert_equal({ topics.keys.first => { 0 => iterator_time, 1 => iterator_time } }, expand) }
  end

  context "when expanding on partitions with times" do
    let(:time1) { Time.now }
    let(:time2) { Time.now + 60 }
    let(:topics) { { "topic1" => { 0 => time1, 5 => time2 } } }

    it { assert_equal({ "topic1" => topics["topic1"] }, expand) }
  end
end
