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
      consumer_groups: {
        virtual_partitions: {
          estimator: {
            sample_size: 10_000,
            distribution: :consistent,
            report_file: "report.json",
            recommended_threshold: 70,
            maybe_threshold: 40,
            score_weights: {
              utilization: 40,
              parallelization: 30,
              balance: 20,
              stability: 10
            }
          }
        }
      }
    }
  end

  let(:estimator) { config[:consumer_groups][:virtual_partitions][:estimator] }
  let(:errors) { contract.call(config).errors }

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }
  end

  context "when report_file is a Pathname" do
    before { estimator[:report_file] = Pathname.new("tmp/report.json") }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when distribution is balanced" do
    before { estimator[:distribution] = :balanced }

    it { assert_predicate contract.call(config), :success? }
  end

  {
    sample_size: [0, "1", nil],
    distribution: [:random, "consistent"],
    report_file: ["", nil, 1],
    recommended_threshold: [-1, 101, 70.0],
    maybe_threshold: [-1, 101, "40"]
  }.each do |key, values|
    values.each do |value|
      context "when #{key} is #{value.inspect}" do
        before { estimator[key] = value }

        it { refute_predicate contract.call(config), :success? }
      end
    end
  end

  %i[utilization parallelization balance stability].each do |weight|
    context "when the #{weight} weight is negative" do
      before { estimator[:score_weights][weight] = -1 }

      it { refute_predicate contract.call(config), :success? }
    end

    context "when the #{weight} weight is not an integer" do
      before { estimator[:score_weights][weight] = 10.0 }

      it { refute_predicate contract.call(config), :success? }
    end
  end

  context "when maybe_threshold is above recommended_threshold" do
    before { estimator[:maybe_threshold] = 71 }

    it { refute_predicate contract.call(config), :success? }

    it do
      assert_equal "must be equal or lower than recommended_threshold", errors[:"consumer_groups.virtual_partitions.estimator.maybe_threshold"]
    end
  end

  context "when maybe_threshold is equal to recommended_threshold" do
    before { estimator[:maybe_threshold] = 70 }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when score weights do not sum up to 100" do
    before { estimator[:score_weights][:stability] = 11 }

    it { refute_predicate contract.call(config), :success? }

    it do
      assert_equal "must sum up to 100", errors[:"consumer_groups.virtual_partitions.estimator.score_weights"]
    end
  end
end
