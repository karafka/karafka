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
  let(:check) { described_class.new.call(topic) }

  let(:contract) { described_class.new }

  context "when patterns configuration is valid" do
    let(:topic) do
      {
        patterns: {
          active: true,
          type: :matcher
        }
      }
    end

    it { assert_predicate check, :success? }
  end

  context "when patterns active attribute is not valid" do
    let(:topic) do
      {
        patterns: {
          active: nil,
          type: :matcher
        }
      }
    end

    it { refute_predicate check, :success? }
  end

  context "when patterns type attribute is not valid" do
    let(:topic) do
      {
        patterns: {
          active: true,
          type: :invalid_type
        }
      }
    end

    it { refute_predicate check, :success? }
  end

  context "when an active matcher pattern uses syntax the classic engine reads differently" do
    let(:topic) do
      {
        active: true,
        kafka: {},
        patterns: {
          active: true,
          type: :matcher,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a-\d/, -> {})
    end

    it { refute_predicate check, :success? }
  end

  context "when an active matcher pattern uses syntax the consumer engine rejects" do
    let(:topic) do
      {
        active: true,
        kafka: { "group.protocol": protocol },
        patterns: {
          active: true,
          type: :matcher,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a\Z/, -> {})
    end

    context "with the protocol written in lower case" do
      let(:protocol) { "consumer" }

      it { refute_predicate check, :success? }
    end

    context "with the protocol written in upper case" do
      let(:protocol) { "CONSUMER" }

      it { refute_predicate check, :success? }
    end
  end

  context "when the libc rejects what an active matcher pattern on the consumer engine uses" do
    let(:topic) do
      {
        active: true,
        kafka: { "group.protocol": "consumer" },
        patterns: {
          active: true,
          type: :matcher,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a(?:-b)?/, -> {})
    end

    it "expect to name the construct and both engines" do
      refute_predicate check, :success?
      message = check.errors.to_h.values.first

      assert_includes message, "the libc of this host or RE2/J on the broker"
      assert_includes message, "(?: (instead: (...))"
    end
  end

  context "when an active matcher pattern uses \\d on the consumer engine" do
    let(:topic) do
      {
        active: true,
        kafka: { "group.protocol": "consumer" },
        patterns: {
          active: true,
          type: :matcher,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a\d/, -> {})
    end

    it { assert_predicate check, :success? }
  end

  context "when an active matcher pattern uses syntax every engine reads as Ruby" do
    let(:topic) do
      {
        active: true,
        kafka: {},
        patterns: {
          active: true,
          type: :matcher,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a-[0-9]/, -> {})
    end

    it { assert_predicate check, :success? }
  end

  context "when the pattern topic is inactive" do
    let(:topic) do
      {
        active: false,
        kafka: {},
        patterns: {
          active: true,
          type: :matcher,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a-\d/, -> {})
    end

    it { assert_predicate check, :success? }
  end

  context "when the topic is a regular one with a bad-syntax pattern" do
    let(:topic) do
      {
        active: true,
        kafka: {},
        patterns: {
          active: true,
          type: :regular,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a-\d/, -> {})
    end

    it { assert_predicate check, :success? }
  end

  context "when the topic was discovered at runtime from a bad-syntax pattern" do
    let(:topic) do
      {
        active: true,
        kafka: {},
        patterns: {
          active: true,
          type: :discovered,
          pattern: pattern
        }
      }
    end

    let(:pattern) do
      Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a-\d/, -> {})
    end

    it { assert_predicate check, :success? }
  end

  context "when the matcher has no pattern object" do
    let(:topic) do
      {
        active: true,
        kafka: {},
        patterns: {
          active: true,
          type: :matcher
        }
      }
    end

    it { assert_predicate check, :success? }
  end

  context "when the pattern is refused" do
    let(:topic) do
      {
        active: true,
        kafka: {},
        patterns: {
          active: true,
          type: :matcher,
          pattern: pattern
        }
      }
    end

    context "with a syntax that has a safe form" do
      let(:pattern) do
        Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a-\d/, -> {})
      end

      it "names the engine, the regexp, the syntax and the safe form" do
        message = check.errors.values.join

        assert_includes message, "the libc of this host"
        assert_includes message, "/a-\\d/"
        assert_includes message, '\d (instead: [0-9])'
      end
    end

    context "with a syntax that has no safe form" do
      let(:pattern) do
        Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /a(?=b)/, -> {})
      end

      it "says there is no simple safe form" do
        assert_includes check.errors.values.join, "(?= (no simple safe form)"
      end
    end
  end
end
