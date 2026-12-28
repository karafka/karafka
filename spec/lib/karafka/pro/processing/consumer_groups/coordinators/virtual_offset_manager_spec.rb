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
  subject(:manager) { described_class.new(topic, partition, offset_metadata_strategy) }

  let(:topic) { rand.to_s }
  let(:partition) { rand(100) }
  let(:offset_metadata_strategy) { :current }
  let(:offset_metadata) { nil }

  context "when having a regular linear marking flow on one group" do
    let(:range) { (0..9).to_a }

    before do
      manager.register(range)
      range.each { |offset| manager.mark(OpenStruct.new(offset: offset), offset_metadata) }
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(9) }
    it { expect(manager.marked).to eq(range) }
  end

  context "when having a reverse linear marking flow on one group" do
    let(:range) { (0..9).to_a }

    before do
      manager.register(range)
      range.reverse_each { |offset| manager.mark(OpenStruct.new(offset: offset), offset.to_s) }
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(9) }
    it { expect(manager.markable.last).to eq("0") }
    it { expect(manager.marked).to eq(range) }
  end

  context "when having a reverse linear marking flow on one group with exact strategy" do
    let(:range) { (0..9).to_a }
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register(range)
      range.reverse_each { |offset| manager.mark(OpenStruct.new(offset: offset), offset.to_s) }
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(9) }
    it { expect(manager.markable.last).to eq("9") }
    it { expect(manager.marked).to eq(range) }
  end

  context "when trying to work with an invalid strategy" do
    let(:offset_metadata_strategy) { :na }
    let(:range) { (0..9).to_a }

    before do
      manager.register(range)
      range.reverse_each { |offset| manager.mark(OpenStruct.new(offset: offset), offset.to_s) }
    end

    it { expect { manager.markable }.to raise_error(Karafka::Errors::UnsupportedCaseError) }
  end

  context "when having a reverse linear marking flow on one group except last" do
    let(:range) { (0..9).to_a }

    before do
      manager.register(range)
      range[1..].reverse_each do |offset|
        manager.mark(OpenStruct.new(offset: offset), offset_metadata)
      end
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(9) }
    it { expect(manager.marked).to eq(range) }
  end

  context "when having last markable on one group" do
    let(:range) { (0..9).to_a }

    before do
      manager.register(range)
      manager.mark(OpenStruct.new(offset: 9), offset_metadata)
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(9) }
    it { expect(manager.marked).to eq(range) }
  end

  context "when not marking at all" do
    let(:range) { (0..9).to_a }

    before { manager.register(range) }

    it { expect(manager.markable?).to be(false) }
    it { expect { manager.markable }.to raise_error(Karafka::Errors::InvalidRealOffsetUsageError) }
    it { expect(manager.marked).to eq([]) }
  end

  context "when marking first on one group" do
    let(:range) { (0..9).to_a }

    before do
      manager.register(range)
      manager.mark(OpenStruct.new(offset: 0), offset_metadata)
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(0) }
    it { expect(manager.marked).to eq([0]) }
  end

  context "when marking from previous group" do
    before do
      range = (10..19).to_a
      manager.register(range)
      manager.mark(OpenStruct.new(offset: 5), offset_metadata)
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(5) }
    it { expect(manager.marked).to eq([5]) }
  end

  context "when having multi-group full linear marking" do
    let(:range) { (0..19).to_a }

    before do
      manager.register(range.select(&:odd?))
      manager.register(range.reject(&:odd?))

      range.each { |offset| manager.mark(OpenStruct.new(offset: offset), offset_metadata) }
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(19) }
    it { expect(manager.marked).to eq(range) }
  end

  context "when having multi-group first even middle marking" do
    let(:range) { (0..19).to_a }

    before do
      manager.register(range.select(&:odd?))
      manager.register(range.reject(&:odd?))

      manager.mark(OpenStruct.new(offset: 10), offset_metadata)
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(0) }
    it { expect(manager.marked).to eq([0, 2, 4, 6, 8, 10]) }
  end

  context "when having multi-group first odd middle marking" do
    before do
      range = (0..19).to_a
      manager.register(range.select(&:odd?))
      manager.register(range.reject(&:odd?))

      manager.mark(OpenStruct.new(offset: 9), offset_metadata)
    end

    it { expect(manager.markable?).to be(false) }
    it { expect { manager.markable }.to raise_error(Karafka::Errors::InvalidRealOffsetUsageError) }
    it { expect(manager.marked).to eq([1, 3, 5, 7, 9]) }
  end

  context "when marking some from many case 1" do
    before do
      range = (0..19).to_a
      manager.register(range.select(&:odd?))
      manager.register(range.reject(&:odd?))

      manager.mark(OpenStruct.new(offset: 3), offset_metadata)
      manager.mark(OpenStruct.new(offset: 12), offset_metadata)
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(4) }
    it { expect(manager.marked).to eq([0, 1, 2, 3, 4, 6, 8, 10, 12]) }
  end

  context "when marking some from many case 2" do
    before do
      range = (0..19).to_a
      manager.register(range.select(&:odd?))
      manager.register(range.reject(&:odd?))

      manager.mark(OpenStruct.new(offset: 13), offset_metadata)
    end

    it { expect(manager.markable?).to be(false) }
    it { expect { manager.markable }.to raise_error(Karafka::Errors::InvalidRealOffsetUsageError) }
    it { expect(manager.marked).to eq([1, 3, 5, 7, 9, 11, 13]) }
  end

  context "when marking until" do
    let(:range) { (0..19).to_a }

    before do
      manager.register(range.select(&:odd?))
      manager.register(range.reject(&:odd?))

      manager.mark_until(OpenStruct.new(offset: 10), offset_metadata)
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(10) }
    it { expect(manager.marked).to eq((0..10).to_a) }
  end

  context "when marking first one higher than first offset" do
    before do
      manager.register([3, 4, 5, 6])
      manager.register([7, 8, 9, 10])

      manager.mark(OpenStruct.new(offset: 10), offset_metadata)
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(2) }
    it { expect(manager.marked).to eq([7, 8, 9, 10]) }
  end

  # Same shape as above (lowest group unmarked, batch not starting at 0, so the materialized real
  # offset falls back to min - 1 = 2) but under the :exact strategy. That fallback offset was never
  # registered in the metadata map, so `markable` used to raise KeyError (F05).
  context "when marking first one higher than first offset with the exact strategy" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([3, 4, 5, 6])
      manager.register([7, 8, 9, 10])

      manager.mark(OpenStruct.new(offset: 10), "10")
    end

    it { expect(manager.markable?).to be(true) }

    it "does not raise and falls back to the current offset metadata" do
      seek, metadata = manager.markable
      expect(seek.offset).to eq(2)
      expect(metadata).to eq("10")
    end
  end

  context "when marking higher than start on 0" do
    before do
      manager.register([0, 1, 2, 4, 5, 6])
      manager.register([7, 8, 9, 10])

      manager.mark(OpenStruct.new(offset: 10), offset_metadata)
    end

    it { expect(manager.markable?).to be(false) }
    it { expect { manager.markable }.to raise_error(Karafka::Errors::InvalidRealOffsetUsageError) }
    it { expect(manager.marked).to eq([7, 8, 9, 10]) }
  end

  context "when an earlier mark does not fill metadata of later walked offsets" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 1, 2])

      manager.mark(OpenStruct.new(offset: 2), nil)
      manager.mark(OpenStruct.new(offset: 0), "a")
    end

    it { expect(manager.markable.first.offset).to eq(2) }
    it { expect(manager.markable.last).to be_nil }
  end

  context "when re-registering an already marked offset" do
    before do
      manager.register([0, 1, 2])

      manager.mark(OpenStruct.new(offset: 2), nil)
      manager.register([1, 2])
      manager.mark(OpenStruct.new(offset: 1), nil)
    end

    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.marked).to eq([0, 1]) }
  end

  context "when marking an older offset after a gap" do
    before do
      manager.register([10])
      manager.register([11])
    end

    it "materializes the offset below the group and then the older marked offset" do
      manager.mark(OpenStruct.new(offset: 11), nil)
      expect(manager.markable.first.offset).to eq(9)

      manager.mark(OpenStruct.new(offset: 5), nil)
      expect(manager.markable.first.offset).to eq(5)
      expect(manager.marked).to eq([5, 11])
    end
  end

  context "when marking after mark_until" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 2, 4])
      manager.register([1, 3, 5])

      manager.mark_until(OpenStruct.new(offset: 2), "a")
      manager.mark(OpenStruct.new(offset: 5), "b")
    end

    it { expect(manager.markable.first.offset).to eq(3) }
    it { expect(manager.markable.last).to eq("b") }
    it { expect(manager.marked).to eq([0, 1, 2, 3, 5]) }
  end

  context "when marking after mark_until reset the metadata of an earlier walked offset" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 7, 11])

      manager.mark(OpenStruct.new(offset: 7), "b")
      manager.mark_until(OpenStruct.new(offset: 5), nil)
      manager.mark(OpenStruct.new(offset: 11), "c")
      manager.register([1])
      manager.mark(OpenStruct.new(offset: 4), nil)
    end

    it { expect(manager.markable.first.offset).to eq(0) }
    it { expect(manager.markable.last).to eq("c") }
    it { expect(manager.marked).to eq([0, 4, 5, 7, 11]) }
  end

  context "when marking out of order with mixed nil and string metadata" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register((0..4).to_a)

      manager.mark(OpenStruct.new(offset: 4), nil)
      manager.mark(OpenStruct.new(offset: 1), "x")
      manager.mark(OpenStruct.new(offset: 3), "y")
    end

    it { expect(manager.markable.first.offset).to eq(4) }
    it { expect(manager.markable.last).to be_nil }
    it { expect(manager.marked).to eq([0, 1, 2, 3, 4]) }
  end

  context "when marking after registering overlapping groups" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 2, 1])
      manager.register([1, 5, 6])

      manager.mark(OpenStruct.new(offset: 6), nil)
      manager.mark(OpenStruct.new(offset: 5), "x")
      manager.mark(OpenStruct.new(offset: 0), "z")
    end

    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.markable.last).to eq("x") }
    it { expect(manager.marked).to eq([0, 1, 5, 6]) }
  end

  context "when marking an offset that a later group also registers" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 1])
      manager.register([2, 1])

      manager.mark(OpenStruct.new(offset: 1), "x")
    end

    it { expect(manager.markable?).to be(true) }
    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.markable.last).to eq("x") }
    it { expect(manager.marked).to eq([0, 1]) }
  end

  context "when a later mark walks past an offset that another group also registers" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 2])
      manager.register([1, 0])

      manager.mark(OpenStruct.new(offset: 0), "a")
      manager.mark(OpenStruct.new(offset: 2), "b")
    end

    it { expect(manager.markable.first.offset).to eq(0) }
    it { expect(manager.markable.last).to eq("a") }
  end

  context "when re-marking a walked offset with no metadata and then marking later" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 1, 3])
      manager.register([2])

      manager.mark(OpenStruct.new(offset: 1), "a")
      manager.mark(OpenStruct.new(offset: 1), nil)
      manager.mark(OpenStruct.new(offset: 3), "z")
    end

    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.markable.last).to eq("z") }
  end

  context "when a later mark does not overwrite metadata set by mark_until" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 10, 30])
      manager.register([20])

      manager.mark(OpenStruct.new(offset: 10), nil)
      manager.mark_until(OpenStruct.new(offset: 20), "u")
      manager.register([15])
      manager.mark(OpenStruct.new(offset: 30), "z")
    end

    it { expect(manager.markable.first.offset).to eq(10) }
    it { expect(manager.markable.last).to eq("u") }
  end

  context "when marking a walked offset with false then no metadata and then marking later" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 1, 5])
      manager.register([2])

      manager.mark(OpenStruct.new(offset: 1), false)
      manager.mark(OpenStruct.new(offset: 1), nil)
      manager.mark(OpenStruct.new(offset: 5), "z")
    end

    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.markable.last).to eq("z") }
  end

  context "when marking an offset of a previous batch after clear" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 5])
      manager.mark(OpenStruct.new(offset: 0), "a")
      manager.clear
      manager.register([3, 4])
      manager.mark(OpenStruct.new(offset: 5), "b")
    end

    it { expect(manager.markable.first.offset).to eq(2) }
    it { expect(manager.markable.last).to eq("b") }
    it { expect(manager.marked).to eq([5]) }
  end

  context "when a later false metadata mark does not overwrite metadata filled by an earlier mark" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([9, 12, 13])
      manager.register([10])

      manager.mark_until(OpenStruct.new(offset: 9), nil)
      manager.mark(OpenStruct.new(offset: 12), "b")
      manager.mark(OpenStruct.new(offset: 13), false)
    end

    it { expect(manager.markable.first.offset).to eq(9) }
    it { expect(manager.markable.last).to eq("b") }
  end

  context "when a later mark keeps the empty-string metadata set by mark_until" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([4, 9])

      manager.mark_until(OpenStruct.new(offset: 14), "")
      manager.mark(OpenStruct.new(offset: 9), "a")
      manager.register([6])
      manager.mark(OpenStruct.new(offset: 3), false)
    end

    it { expect(manager.markable.first.offset).to eq(4) }
    it { expect(manager.markable.last).to eq("") }
  end

  context "when marking the same unregistered offset more than once" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.mark(OpenStruct.new(offset: 9), nil)
      manager.mark(OpenStruct.new(offset: 9), "b")
    end

    it { expect(manager.groups).to eq([[9]]) }
    it { expect(manager.markable.first.offset).to eq(9) }
    it { expect(manager.markable.last).to eq("b") }
  end

  context "when marking the last offset after a group re-registers an earlier offset" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([30])
      manager.register([29, 30, 38])

      manager.mark(OpenStruct.new(offset: 38), "")
    end

    it { expect(manager.markable.first.offset).to eq(38) }
    it { expect(manager.markable.last).to eq("") }
  end

  context "when marking an unsorted group after marking until one of its offsets" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([102, 100, 81])

      manager.mark_until(OpenStruct.new(offset: 101), nil)
      manager.mark(OpenStruct.new(offset: 81), nil)
    end

    it { expect(manager.markable.first.offset).to eq(102) }
    it { expect(manager.markable.last).to be_nil }
  end

  context "when a later string mark fills a walked offset re-marked with no metadata" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([200])
      manager.register([196, 202, 203])

      manager.mark(OpenStruct.new(offset: 202), "b")
      manager.mark(OpenStruct.new(offset: 196), nil)
      manager.mark(OpenStruct.new(offset: 203), "a")
    end

    it { expect(manager.markable.first.offset).to eq(196) }
    it { expect(manager.markable.last).to eq("a") }
  end

  context "when re-marking the same offset with no metadata and then with a string" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([8])
      manager.register([7, 9])

      manager.mark(OpenStruct.new(offset: 9), nil)
      manager.mark(OpenStruct.new(offset: 9), "a")
    end

    it { expect(manager.markable.first.offset).to eq(7) }
    it { expect(manager.markable.last).to eq("a") }
  end

  context "when marking an offset that a later group registers after a lower offset" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([57])
      manager.register([54, 57])

      manager.mark(OpenStruct.new(offset: 57), "a")
    end

    it { expect(manager.markable.first.offset).to eq(53) }
    it { expect(manager.markable.last).to eq("a") }
  end

  context "when a later string mark fills a walked offset re-marked with false metadata" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([200])
      manager.register([196, 202, 203])

      manager.mark(OpenStruct.new(offset: 202), "b")
      manager.mark(OpenStruct.new(offset: 196), false)
      manager.mark(OpenStruct.new(offset: 203), "a")
    end

    it { expect(manager.markable.first.offset).to eq(196) }
    it { expect(manager.markable.last).to eq("a") }
  end

  context "when mark_until with false metadata leaves earlier offsets without it" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 7, 11])

      manager.mark(OpenStruct.new(offset: 7), "b")
      manager.mark_until(OpenStruct.new(offset: 5), false)
      manager.mark(OpenStruct.new(offset: 11), "c")
      manager.register([1])
      manager.mark(OpenStruct.new(offset: 4), nil)
    end

    it { expect(manager.markable.first.offset).to eq(0) }
    it { expect(manager.markable.last).to eq("c") }
  end

  context "when re-registering an offset already marked with metadata" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([0, 1, 2])

      manager.mark(OpenStruct.new(offset: 2), "a")
      manager.register([1, 2])
      manager.mark(OpenStruct.new(offset: 1), "b")
    end

    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.markable.last).to eq("b") }
    it { expect(manager.marked).to eq([0, 1]) }
  end

  context "when the same group is registered again after clear" do
    let(:offset_metadata_strategy) { :exact }

    before do
      group = [0, 1]

      manager.register(group)
      manager.mark(OpenStruct.new(offset: 1), nil)
      manager.clear
      manager.register(group)
      manager.mark(OpenStruct.new(offset: 1), nil)
    end

    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.marked).to eq([0, 1]) }
  end

  context "when the same group with metadata is registered again after clear" do
    let(:offset_metadata_strategy) { :exact }

    before do
      group = [0, 1]

      manager.register(group)
      manager.mark(OpenStruct.new(offset: 1), "a")
      manager.clear
      manager.register(group)
      manager.mark(OpenStruct.new(offset: 1), "b")
    end

    it { expect(manager.markable.first.offset).to eq(1) }
    it { expect(manager.markable.last).to eq("b") }
    it { expect(manager.marked).to eq([0, 1]) }
  end

  context "when re-registering a marked offset shared with another group" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([11])
      manager.register([11, 13])

      manager.mark(OpenStruct.new(offset: 13), "b")
      manager.register([11])
      manager.mark(OpenStruct.new(offset: 13), "b")
    end

    it { expect(manager.marked).to eq([11, 13]) }
  end

  context "when a metadata removing mark lands on an offset shared with another group" do
    let(:offset_metadata_strategy) { :exact }

    before do
      manager.register([12, 13])
      manager.register([12, 14])

      manager.mark(OpenStruct.new(offset: 14), "a")
      manager.mark(OpenStruct.new(offset: 12), nil)
      manager.mark(OpenStruct.new(offset: 14), "a")
    end

    it { expect(manager.markable.first.offset).to eq(12) }
    it { expect(manager.markable.last).to eq("a") }
  end

  context "when registering a big group" do
    let(:group) { (0...1_000).to_a }

    let(:allocated) do
      # Warm up, so one-time allocations are not counted
      manager.register(group)
      manager.clear

      before = GC.stat(:total_allocated_objects)
      manager.register(group)
      GC.stat(:total_allocated_objects) - before
    end

    before do
      skip("GC allocation stats are not available") unless GC.stat.key?(:total_allocated_objects)
    end

    it "expect not to allocate per offset" do
      expect(allocated).to be < 100
    end
  end
end
