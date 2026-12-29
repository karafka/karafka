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
  # Minitest reserves `metadata`
  let(:message_metadata) { build(:messages_message).metadata }

  describe "#headers" do
    context "when metadata was not cleaned" do
      it { message_metadata.headers }
    end

    context "when metadata was cleaned" do
      let(:expected_error) { Karafka::Pro::Cleaner::Errors::MessageCleanedError }

      before { message_metadata.clean! }

      it { assert_raises(expected_error) { message_metadata.headers } }
    end
  end

  describe "#key" do
    context "when metadata metadata was not cleaned" do
      it { message_metadata.key }
    end

    context "when metadata was cleaned" do
      let(:expected_error) { Karafka::Pro::Cleaner::Errors::MessageCleanedError }

      before { message_metadata.clean! }

      it { assert_raises(expected_error) { message_metadata.key } }
    end
  end

  describe "#cleaned? and #clean!" do
    context "when metadata was not cleaned" do
      it { assert_same false, message_metadata.cleaned? }
      it { refute_same false, message_metadata.raw_key }
      it { refute_same false, message_metadata.raw_headers }
    end

    context "when metadata was cleaned" do
      before { message_metadata.clean! }

      it { assert_same true, message_metadata.cleaned? }
      it { assert_same false, message_metadata.raw_key }
      it { assert_same false, message_metadata.raw_headers }
    end

    context "when metadata was deserialized and cleaned" do
      before do
        message_metadata.key
        message_metadata.headers
        message_metadata.clean!
      end

      it { assert_same true, message_metadata.cleaned? }
      it { assert_same false, message_metadata.raw_key }
      it { assert_same false, message_metadata.raw_headers }
    end
  end
end
