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
  context "when trying to define invalid schema" do
    it "expect to fail" do
      expect do
        described_class.define do
          schedule(id: '#$%^&*(', cron: "* * * * *")
        end
      end.to raise_error(Karafka::Errors::InvalidConfigurationError)
    end
  end

  describe "#post_setup" do
    let(:original_logging) { Karafka::App.config.recurring_tasks.logging }

    before do
      original_logging
      Karafka::App.config.recurring_tasks.logging = false
    end

    after { Karafka::App.config.recurring_tasks.logging = original_logging }

    it "expect not to subscribe the executions listener" do
      described_class.post_setup(Karafka::App.config)

      expect(Karafka.monitor.listeners["recurring_tasks.task.executed"]).to be_empty
    end
  end
end
