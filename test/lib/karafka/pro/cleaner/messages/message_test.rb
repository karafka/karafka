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
  # Minitest reserves `message`
  let(:consumed_message) { build(:messages_message) }

  describe "#payload" do
    context "when message was not cleaned" do
      it { consumed_message.payload }
    end

    context "when message was cleaned" do
      let(:expected_error) { Karafka::Pro::Cleaner::Errors::MessageCleanedError }

      before { consumed_message.clean! }

      it { assert_raises(expected_error) { consumed_message.payload } }
    end
  end

  describe "#cleaned? and #clean!" do
    context "when message was not cleaned" do
      it { assert_same false, consumed_message.cleaned? }
      it { refute_same false, consumed_message.raw_payload }
      it { assert_same false, consumed_message.deserialized? }
    end

    context "when message was cleaned" do
      before { consumed_message.clean! }

      it { assert_same true, consumed_message.cleaned? }
      it { assert_same false, consumed_message.deserialized? }
      it { assert_same false, consumed_message.raw_payload }
      it { assert_same true, consumed_message.metadata.cleaned? }
    end

    context "when message was cleaned with metadata cleaning disabled" do
      before { consumed_message.clean!(metadata: false) }

      it { assert_same true, consumed_message.cleaned? }
      it { assert_same false, consumed_message.deserialized? }
      it { assert_same false, consumed_message.raw_payload }
      it { assert_same false, consumed_message.metadata.cleaned? }
      it { assert_nil consumed_message.metadata.key }
      it { assert_equal({}, consumed_message.metadata.headers) }
    end

    context "when message was deserialized and cleaned" do
      before do
        consumed_message.payload
        consumed_message.clean!
      end

      it { assert_same true, consumed_message.cleaned? }
      it { assert_same false, consumed_message.deserialized? }
      it { assert_same false, consumed_message.raw_payload }
    end
  end
end
