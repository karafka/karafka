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
  let(:topic) { build(:routing_topic) }

  describe "#virtual_partitions" do
    context "when we use virtual_partitions without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.virtual_partitions.active?
        assert_nil topic.virtual_partitions.partitioner
        assert_equal Karafka::App.config.concurrency, topic.virtual_partitions.max_partitions
        assert_equal :consistent, topic.virtual_partitions.distribution
      end
    end

    context "when we define partitioner only" do
      it "expect to use proper active status" do
        topic.virtual_partitions(partitioner: ->(_) { rand })
        assert_same true, topic.virtual_partitions.active?
        assert_equal Karafka::App.config.concurrency, topic.virtual_partitions.max_partitions
        assert_equal :consistent, topic.virtual_partitions.distribution
      end
    end

    context "when we define partitioner and max_partitions" do
      it "expect to use proper active status" do
        topic.virtual_partitions(partitioner: ->(_) { rand }, max_partitions: 7)
        assert_same true, topic.virtual_partitions.active?
        assert_equal 7, topic.virtual_partitions.max_partitions
        assert_equal :consistent, topic.virtual_partitions.distribution
      end
    end

    context "when we define distribution" do
      it "expect to use balanced distribution" do
        topic.virtual_partitions(partitioner: ->(_) { rand }, distribution: :balanced)
        assert_same true, topic.virtual_partitions.active?
        assert_equal :balanced, topic.virtual_partitions.distribution
      end

      it "expect to use consistent distribution" do
        topic.virtual_partitions(partitioner: ->(_) { rand }, distribution: :consistent)
        assert_same true, topic.virtual_partitions.active?
        assert_equal :consistent, topic.virtual_partitions.distribution
      end
    end

    context "when using consistent distribution" do
      it "uses Consistent distributor" do
        topic.virtual_partitions(
          max_partitions: 10,
          partitioner: ->(_msg) { rand(10) },
          distribution: :consistent
        )

        assert_kind_of Karafka::Pro::Processing::ConsumerGroups::VirtualPartitions::Distributors::Consistent, topic.virtual_partitions.distributor
      end
    end

    context "when using balanced distribution" do
      it "uses Balanced distributor" do
        topic.virtual_partitions(
          max_partitions: 10,
          partitioner: ->(_msg) { rand(10) },
          distribution: :balanced
        )

        assert_kind_of Karafka::Pro::Processing::ConsumerGroups::VirtualPartitions::Distributors::Balanced, topic.virtual_partitions.distributor
      end
    end

    context "when distribution is not specified" do
      it "uses Consistent distributor as default" do
        topic.virtual_partitions(
          max_partitions: 10,
          partitioner: ->(_msg) { rand(10) }
        )

        assert_kind_of Karafka::Pro::Processing::ConsumerGroups::VirtualPartitions::Distributors::Consistent, topic.virtual_partitions.distributor
      end
    end

    context "when distribution is invalid" do
      it "raises an error" do
        assert_raises(Karafka::Errors::UnsupportedCaseError) do
          topic.virtual_partitions(
            max_partitions: 10,
            partitioner: ->(_msg) { rand(10) },
            distribution: :invalid
          ).distributor
        end
      end
    end
  end

  describe "#virtual_partitions?" do
    context "when active" do
      before { topic.virtual_partitions(partitioner: ->(_) { rand }) }

      it { assert_same true, topic.virtual_partitions? }
    end

    context "when not active" do
      before { topic.virtual_partitions(partitioner: nil) }

      it { assert_same false, topic.virtual_partitions? }
    end
  end

  describe "#reducer" do
    let(:reducer) { topic.virtual_partitions.reducer }

    before { Karafka::App.config.stubs(:concurrency).returns(concurrency) }

    context "when using default reducer" do
      context "when concurrency is set to 1" do
        let(:concurrency) { 1 }

        it "expect to reduce all to one value" do
          reduced = Array.new(100) { |i| reducer.call(i) }

          assert_equal 1, reduced.uniq.size
        end

        it "expect to also reduce and other random stuff to 1" do
          reduced = Array.new(100) { reducer.call(rand.to_s) }

          assert_equal 1, reduced.uniq.size
        end
      end

      context "when concurrency is set to 5" do
        let(:concurrency) { 5 }

        it "expect to reduce all to 5" do
          reduced = Array.new(5) { |i| reducer.call(i) }

          assert_equal 5, reduced.uniq.size
        end
      end

      # yes 10, not 11 because this is fast but not perfect, this is why we give an option to use
      # custom reducers
      context "when concurrency is set to 11" do
        let(:concurrency) { 11 }

        it "expect to reduce all numericals to 10" do
          reduced = Array.new(11) { |i| reducer.call(i) }

          assert_equal 10, reduced.uniq.size
        end
      end

      context "when concurrency is set to 21" do
        let(:concurrency) { 21 }

        it "expect to reduce all numericals to 17" do
          reduced = Array.new(21) { |i| reducer.call(i) }

          assert_equal 17, reduced.uniq.size
        end
      end
    end
  end

  describe "#to_h" do
    it { assert_equal topic.virtual_partitions.to_h, topic.to_h[:virtual_partitions] }
  end
end
