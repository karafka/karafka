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
  let(:cipher) { described_class.new }

  before do
    Karafka::App.config.encryption.stubs(
      public_key: fixture_file("rsa/public_key_1.pem"),
      private_keys: { "1" => fixture_file("rsa/private_key_1.pem") }
    )
  end

  let(:direct_limit) do
    OpenSSL::PKey::RSA.new(fixture_file("rsa/public_key_1.pem")).n.num_bytes - 11
  end

  describe "#encrypt and #decrypt" do
    it "round-trips payloads up to the RSA PKCS1 capacity" do
      content = "a" * direct_limit

      assert_equal content, cipher.decrypt("1", cipher.encrypt(content))
    end

    it "cannot encrypt payloads exceeding the RSA PKCS1 capacity" do
      # jruby-openssl older than 0.19.4 raises a Java exception instead of `PKeyError`
      if defined?(JOpenSSL::VERSION) && Gem::Version.new(JOpenSSL::VERSION) < Gem::Version.new("0.19.4")
        skip "jruby-openssl raises a Java exception"
      end

      # Class-only assertion: the message and the exact class (RSAError vs PKeyError) differ
      # across OpenSSL 1.1/3.x builds
      assert_raises(OpenSSL::PKey::PKeyError) { cipher.encrypt("a" * (direct_limit + 1)) }
    end
  end

  describe "#decrypt" do
    let(:modulus) { OpenSSL::PKey::RSA.new(fixture_file("rsa/public_key_1.pem")).n }

    it "raises an RSA error for content of the modulus size not below the modulus" do
      error = assert_raises(OpenSSL::PKey::RSAError) { cipher.decrypt("1", modulus.to_s(2)) }

      assert_equal "data too large for modulus", error.message
    end

    it "raises an RSA error for content longer than the modulus" do
      error = assert_raises(OpenSSL::PKey::RSAError) { cipher.decrypt("1", "\x00".b * (modulus.num_bytes + 1)) }

      assert_equal "data too large for modulus", error.message
    end
  end

  describe "#warmup" do
    let(:ciphertext) { "x" * (direct_limit + 11) }

    before do
      ciphertext
      cipher.warmup(Karafka::App.config.encryption)
      OpenSSL::PKey::RSA.any_instance.stubs(:n).raises(RuntimeError)
    end

    it "caches the key moduli, so the format check does not read the keys again" do
      assert_same true, cipher.owns?("1", ciphertext)
    end
  end

  describe "#owns?" do
    it "recognizes content of exactly the key modulus size as its own format" do
      assert_same true, cipher.owns?("1", cipher.encrypt("content"))
    end

    it "does not claim content of any other size" do
      assert_same false, cipher.owns?("1", "too short")
      assert_same false, cipher.owns?("1", "x" * 1_000)
    end

    it "raises on an unknown key version like any other key resolution" do
      assert_raises(Karafka::Pro::Encryption::Errors::PrivateKeyNotFoundError) { cipher.owns?("2", "x") }
    end
  end
end
