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
  describe "#pre_setup" do
    let(:config) do
      config = Karafka::App.config.deep_dup
      config.compile
      config
    end

    it "expect to add the fetched_partitions_only setting defaulting to false" do
      described_class.pre_setup(config)

      expect(config.internal.statistics.consumer_groups.fetched_partitions_only).to be(false)
    end
  end

  describe "#post_setup" do
    subject(:post_setup) { described_class.post_setup(config) }

    let(:config) do
      config = Karafka::App.config.deep_dup
      config.compile
      config
    end

    context "when fetched_partitions_only is a boolean" do
      it "expect to pass validation" do
        expect { post_setup }.not_to raise_error
      end
    end

    context "when fetched_partitions_only is not a boolean" do
      before do
        config.internal.statistics.consumer_groups.fetched_partitions_only = "yes"
      end

      it "expect to raise the invalid configuration error" do
        expect { post_setup }.to raise_error(Karafka::Errors::InvalidConfigurationError)
      end
    end
  end

  describe "#post_fork" do
    it "expect to return true" do
      expect(described_class.post_fork(Karafka::App.config, nil)).to be(true)
    end
  end
end
