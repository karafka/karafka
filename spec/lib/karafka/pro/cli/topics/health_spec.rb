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

# Karafka Pro topics health run through the CLI should print the cluster failure and exit
# with 1 instead of crashing with a Ruby backtrace

RSpec.describe_current do
  describe "through Cli.start" do
    before do
      stub_const("ARGV", %w[topics health])
      allow(Karafka::Admin)
        .to receive(:cluster_info)
        .and_raise(Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT))
    end

    it "expect to print the failure and exit with 1" do
      expect { Karafka::Cli.start }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
        .and output(/Checking topics health .*failed.*Local: Timed out/m).to_stdout
    end
  end
end
