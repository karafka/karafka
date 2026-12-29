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
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#periodic_job" do
    context "when we use periodic_job without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.periodic_job.active?
        assert_equal 5_000, topic.periodic_job.interval
      end
    end

    context "when used via the periodic alias without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.periodic.active?
        assert_equal 5_000, topic.periodic_job.interval
      end
    end

    context "when we use periodic_job with active status" do
      it "expect to use proper active status" do
        topic.periodic(true)
        assert_same true, topic.periodic_job.active?
      end
    end

    context "when we use periodic_job multiple times with different values" do
      it "expect to use proper active status" do
        topic.periodic(true)
        topic.periodic(false)
        assert_same true, topic.periodic_job.active?
        assert_equal 5_000, topic.periodic_job.interval
      end
    end

    context "when initialized only with interval" do
      it "expect to use proper active status and interval" do
        topic.periodic(interval: 2_500)
        assert_same true, topic.periodic_job.active?
        assert_equal 2_500, topic.periodic_job.interval
      end
    end
  end

  describe "#periodic_job?" do
    context "when active" do
      before { topic.periodic(true) }

      it { assert_same true, topic.periodic_job? }
    end

    context "when not active" do
      before { topic.periodic(false) }

      it { assert_same false, topic.periodic_job? }
    end
  end

  describe "#to_h" do
    it do
      # Materializes the config, so it has to run before the config is read
      topic_hash = topic.to_h

      assert_equal topic.periodic_job.to_h, topic_hash[:periodic_job]
    end
  end
end
