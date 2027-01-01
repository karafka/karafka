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
  let(:action) do
    Class.new(described_class) do
      action_name "spec"
      returns :name, configs: %i[name]

      class << self
        def mode
          :read
        end
      end
    end
  end

  describe ".returns" do
    it { assert_empty described_class.fields }
    it { assert_equal({ name: [], configs: %i[name] }, action.fields) }

    context "when an inheriting action adds fields" do
      let(:richer) { Class.new(action) { returns :lag_reported, configs: %i[name source] } }

      it "expect to keep the inherited fields and add the new ones" do
        assert_equal({ name: [], configs: %i[name source], lag_reported: [] }, richer.fields)
      end

      it "expect not to change the action it inherits from" do
        richer

        assert_equal({ name: [], configs: %i[name] }, action.fields)
      end
    end

    it "expect an inheriting action without own fields to have the inherited ones" do
      assert_equal action.fields, Class.new(action).fields
    end
  end

  describe ".field_names" do
    it { assert_equal %w[name configs configs.name], action.field_names }
  end

  describe ".to_h" do
    it "expect to list the output fields" do
      assert_equal %w[name configs configs.name], action.to_h[:fields]
    end
  end

  describe "#call" do
    it { assert_raises(NotImplementedError) { described_class.new.call } }
  end
end
