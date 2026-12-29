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
  let(:current_schema_version) { Karafka::Pro::ScheduledMessages::SCHEMA_VERSION }

  let(:expected_error) { Karafka::Pro::ScheduledMessages::Errors::IncompatibleSchemaError }

  describe ".call" do
    context "when the message schema version is compatible" do
      # Minitest reserves `message`
      let(:scheduled_message) do
        stub(headers: { "schedule_schema_version" => current_schema_version }).responds_like_instance_of(Karafka::Messages::Message)
      end

      it "does not raise an error" do
        described_class.call(scheduled_message)
      end
    end

    context "when the message schema version is lower than current version" do
      let(:scheduled_message) do
        stub(headers: { "schedule_schema_version" => "0.0.0" }).responds_like_instance_of(Karafka::Messages::Message)
      end

      it "does not raise an error" do
        described_class.call(scheduled_message)
      end
    end

    context "when the message schema version is higher than current version" do
      let(:scheduled_message) do
        stub(headers: { "schedule_schema_version" => "2.0.0" }).responds_like_instance_of(Karafka::Messages::Message)
      end

      it "raises an IncompatibleSchemaError" do
        assert_raises(expected_error) { described_class.call(scheduled_message) }
      end
    end

    context "when the lower message schema version is lexicographically greater" do
      before { override_const("Karafka::Pro::ScheduledMessages::SCHEMA_VERSION", "1.10.0") }

      let(:scheduled_message) do
        stub(headers: { "schedule_schema_version" => "1.2.0" }).responds_like_instance_of(Karafka::Messages::Message)
      end

      it "does not raise an error" do
        described_class.call(scheduled_message)
      end
    end

    context "when the higher message schema version is lexicographically lower" do
      before { override_const("Karafka::Pro::ScheduledMessages::SCHEMA_VERSION", "1.2.0") }

      let(:scheduled_message) do
        stub(headers: { "schedule_schema_version" => "1.10.0" }).responds_like_instance_of(Karafka::Messages::Message)
      end

      it "raises an IncompatibleSchemaError" do
        assert_raises(expected_error) { described_class.call(scheduled_message) }
      end
    end
  end
end
