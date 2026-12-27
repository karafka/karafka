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
  it { expect(described_class).to be < Karafka::Routing::Features::Base }

  describe ".post_setup" do
    let(:monitor) do
      Karafka::Core::Monitoring::Monitor.new(Karafka::Instrumentation::Notifications.new)
    end
    let(:config) { Karafka::App.config }
    let(:reporter) { instance_double(described_class::SyntaxReporter) }

    before do
      allow(config).to receive(:monitor).and_return(monitor)
      allow(described_class::SyntaxReporter).to receive(:new).and_return(reporter)
    end

    it "expect to report the patterns on warmup" do
      expect(reporter).to receive(:call).once

      described_class.post_setup(config)

      monitor.instrument("app.before_warmup", caller: self)
    end

    it "expect not to report before the warmup" do
      expect(reporter).not_to receive(:call)

      described_class.post_setup(config)
    end

    it "expect to report the patterns on running when there was no warmup, as in an embedded start" do
      expect(reporter).to receive(:call).once

      described_class.post_setup(config)

      monitor.instrument("app.running", caller: self, server_id: "x")
    end

    it "expect to report once when warmup runs and then the server runs" do
      expect(reporter).to receive(:call).once

      described_class.post_setup(config)

      monitor.instrument("app.before_warmup", caller: self)
      monitor.instrument("app.running", caller: self, server_id: "x")
    end

    it "expect to report once when running arrives twice" do
      expect(reporter).to receive(:call).once

      described_class.post_setup(config)

      monitor.instrument("app.running", caller: self, server_id: "x")
      monitor.instrument("app.running", caller: self, server_id: "x")
    end

    it "expect not to report again on running when the report on warmup raised" do
      expect(reporter).to receive(:call).once.and_raise(StandardError)

      described_class.post_setup(config)

      expect { monitor.instrument("app.before_warmup", caller: self) }.to raise_error(StandardError)

      monitor.instrument("app.running", caller: self, server_id: "x")
    end

    it "expect a second setup with the same monitor to report only once" do
      expect(reporter).to receive(:call).once

      described_class.post_setup(config)
      described_class.post_setup(config)

      monitor.instrument("app.before_warmup", caller: self)
    end

    it "expect a second setup with the same monitor to report only once on running" do
      expect(reporter).to receive(:call).once

      described_class.post_setup(config)
      described_class.post_setup(config)

      monitor.instrument("app.running", caller: self, server_id: "x")
    end
  end
end
