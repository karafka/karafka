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
  let(:builder) do
    Karafka::Routing::Builder.new.tap do |builder|
      builder.singleton_class.prepend described_class
    end
  end

  let(:cg) { builder.first }

  describe "#pattern" do
    context "when defining pattern without any extra settings" do
      before do
        builder.pattern(/test/) do
          consumer Class.new(Karafka::BaseConsumer)
        end
      end

      it { assert_includes cg.topics.first.name, "karafka-pattern" }
      it { refute_nil cg.topics.first.consumer }
      it { assert_equal(/test/, cg.patterns.first.regexp) }
    end

    context "when defining named pattern without any extra settings" do
      before do
        builder.pattern("my-name", /test/) do
          consumer Class.new(Karafka::BaseConsumer)
        end
      end

      it { assert_equal "my-name", cg.topics.first.name }
      it { refute_nil cg.topics.first.consumer }
      it { assert_equal(/test/, cg.patterns.first.regexp) }
    end

    context "when defining pattern with extra settings" do
      before do
        builder.pattern(/test/) do
          consumer Class.new(Karafka::BaseConsumer)
          manual_offset_management(true)
        end
      end

      it { assert_same true, cg.topics.first.manual_offset_management? }
    end

    context "when defining named pattern with extra settings" do
      before do
        builder.pattern("my-name", /test/) do
          consumer Class.new(Karafka::BaseConsumer)
          manual_offset_management(true)
        end
      end

      it { assert_same true, cg.topics.first.manual_offset_management? }
      it { assert_equal "my-name", cg.topics.first.name }
    end
  end
end
