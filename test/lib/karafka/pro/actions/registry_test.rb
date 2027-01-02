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
  let(:registry) { described_class.new }

  let(:lags) { Karafka::Pro::Actions::Queries::Lags }
  let(:replacement) { Class.new(lags) }
  let(:errors) { Karafka::Pro::Actions::Errors }

  it { assert_empty registry.to_a }

  context "when adding a read action" do
    before { registry.add(lags) }

    it { assert_equal lags, registry.fetch("lags") }
    it { assert_equal lags, registry.fetch(:lags) }
  end

  context "when adding the same action twice" do
    before { 2.times { registry.add(lags) } }

    it { assert_equal [lags], registry.to_a }
  end

  context "when replacing an action with its subclass" do
    before do
      registry.add(lags)
      registry.add(replacement)
    end

    it { assert_equal replacement, registry.fetch("lags") }
  end

  context "when replacing an action with a class that does not inherit from it" do
    let(:other) { Class.new(Karafka::Pro::Actions::Read) { action_name "lags" } }

    before { registry.add(lags) }

    it { assert_raises(errors::InvalidActionError) { registry.add(other) } }
  end

  context "when replacing a subclass with its parent" do
    before { registry.add(replacement) }

    it { assert_raises(errors::InvalidActionError) { registry.add(lags) } }
  end

  context "when adding something that is not a read action" do
    it { assert_raises(errors::InvalidActionError) { registry.add(Karafka::Pro::Actions::Base) } }
    it { assert_raises(errors::InvalidActionError) { registry.add(Class.new) } }

    it "expect to reject a Base subclass that is not a read action" do
      write = Class.new(Karafka::Pro::Actions::Base) { action_name "write" }

      assert_raises(errors::InvalidActionError) { registry.add(write) }
    end
  end

  context "when fetching an unknown action" do
    it "expect to raise with its name" do
      error = assert_raises(errors::UnknownActionError) { registry.fetch("delete") }

      assert_equal "delete", error.message
    end
  end

  context "when cleared" do
    before do
      registry.add(lags)
      registry.clear
    end

    it { assert_empty registry.to_a }
  end
end
