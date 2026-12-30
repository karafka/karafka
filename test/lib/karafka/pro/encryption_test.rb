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
  describe "envelope openssl constraint" do
    let(:verification) { Karafka::Constraints.verify!(:config, config) }

    let(:mode) { :envelope }

    # Isolated real config (see the post_setup describe for the isolation rationale)
    let(:config) do
      config = Karafka::App.config.deep_dup
      config.compile
      config.encryption = Karafka::App.config.encryption.deep_dup
      config.encryption.compile
      config.encryption.active = true
      config.encryption.mode = mode
      config
    end

    context "when envelope mode runs on a recent enough openssl gem" do
      it "expect to pass" do
        # JRuby-OpenSSL reports 2.2.3
        if Gem::Version.new(OpenSSL::VERSION) < Gem::Version.new("3.0.0")
          skip "the openssl gem is older than 3.0"
        end

        verification
      end
    end

    context "when envelope mode runs on an openssl gem too old for the EVP PKey API" do
      before do
        override_const("RUBY_ENGINE", "ruby")
        override_const("OpenSSL::VERSION", "2.2.1")
      end

      it "expect to raise the dependency constraints error" do
        error = assert_raises(Karafka::Errors::DependencyConstraintsError) { verification }

        assert_equal "encryption.mode = :envelope requires the openssl gem >= 3.0, 2.2.1 detected", error.message
      end
    end

    context "when envelope mode runs on JRuby" do
      before do
        override_const("RUBY_ENGINE", "jruby")
        override_const("OpenSSL::VERSION", "2.2.3")
      end

      it "expect to raise the dependency constraints error with the engine" do
        error = assert_raises(Karafka::Errors::DependencyConstraintsError) { verification }

        assert_equal "jruby", error.message
      end
    end

    context "when direct mode runs on an openssl gem too old for the EVP PKey API" do
      let(:mode) { :direct }

      before { override_const("OpenSSL::VERSION", "2.2.1") }

      it "expect not to raise as the EVP API is not used" do
        verification
      end
    end

    context "when encryption is not active on an old openssl gem" do
      before do
        config.encryption.active = false
        override_const("OpenSSL::VERSION", "2.2.1")
      end

      it "expect not to raise" do
        verification
      end
    end
  end

  describe "#post_setup component wiring" do
    let(:post_setup) { described_class.post_setup(config) }

    let(:mode) { :envelope }
    # A real, structurally isolated copy of the app config: assignments on it (including the
    # parser injection performed by post_setup) do not leak to the shared instance. Two shared
    # references need explicit replacement though: the encryption node (a leaf default shared
    # by reference across dups) and the producer service object.
    let(:config) do
      config = Karafka::App.config.deep_dup
      config.compile
      config.encryption = Karafka::App.config.encryption.deep_dup
      config.encryption.compile
      config.encryption.active = true
      config.encryption.mode = mode
      config.encryption.public_key = fixture_file("rsa/public_key_1.pem")
      # Fresh cipher local to this dup, so the warmup performed by post_setup does not touch
      # the shared default cipher instance
      config.encryption.cipher = Karafka::Pro::Encryption::Cipher.new
      config.producer = Struct.new(:middleware).new([])
      config
    end

    context "when encryption is active" do
      let(:warmup_calls) { [] }

      before do
        calls = warmup_calls
        config.encryption.cipher.define_singleton_method(:warmup) do |*args|
          calls << args
          super(*args)
        end
      end

      it "expect to inject both components and warm the cipher with the given config" do
        post_setup
        assert_equal 1, config.producer.middleware.size
        assert_equal [[config]], warmup_calls
        assert_kind_of Karafka::Pro::Encryption::Messages::Parser, config.internal.messages.parser
        # The shared config remains untouched by the injections and the local encryption
        # reconfiguration
        refute_kind_of Karafka::Pro::Encryption::Messages::Parser, Karafka::App.config.internal.messages.parser
        assert_same false, Karafka::App.config.encryption.active
      end
    end

    context "when envelope mode runs on an openssl gem too old for the EVP PKey API" do
      before { override_const("OpenSSL::VERSION", "2.2.1") }

      it "expect to wire components regardless (the constraint is verified centrally)" do
        post_setup
        assert_equal 1, config.producer.middleware.size
      end
    end

    context "when encryption is not active" do
      before { config.encryption.active = false }

      it "expect not to inject anything" do
        post_setup
        assert_empty config.producer.middleware
      end
    end
  end
end
