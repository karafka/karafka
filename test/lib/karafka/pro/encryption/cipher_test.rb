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

  # JRuby-OpenSSL has no `PKey::RSA#encrypt` and `#decrypt`, needed by the envelope mode
  def skip_without_rsa_encryption
    skip "PKey::RSA#encrypt is not available" unless OpenSSL::PKey::RSA.method_defined?(:encrypt)
  end

  describe "#encrypt and #decrypt" do
    let(:content) { "this is a message" }

    context "when using correct keys" do
      it "expect to be able to descrypt and encrypt" do
        assert_equal content, cipher.decrypt("1", cipher.encrypt(content))
      end
    end

    context "when trying to use non-existing key" do
      let(:expected_error) { Karafka::Pro::Encryption::Errors::PrivateKeyNotFoundError }

      it "expect to raise error" do
        assert_raises(expected_error) { cipher.decrypt("2", content) }
      end
    end
  end

  describe "mode dispatch on encryption" do
    let(:modulus_size) do
      OpenSSL::PKey::RSA.new(fixture_file("rsa/public_key_1.pem")).n.num_bytes
    end

    it "produces the direct RSA format in the default direct mode" do
      assert_equal modulus_size, cipher.encrypt("content").bytesize
    end

    context "when envelope mode is configured" do
      before do
        skip_without_rsa_encryption

        Karafka::App.config.encryption.stubs(:mode).returns(:envelope)
      end

      it "produces the envelope format" do
        assert_operator cipher.encrypt("content").bytesize, :>, modulus_size
      end

      it "supports payloads beyond the direct RSA capacity" do
        content = "a" * 10_000

        assert_equal content, cipher.decrypt("1", cipher.encrypt(content))
      end
    end
  end

  describe "format routing on decryption" do
    it "decrypts direct format payloads while in envelope mode" do
      direct = cipher.encrypt("legacy at rest")

      Karafka::App.config.encryption.stubs(:mode).returns(:envelope)

      assert_equal "legacy at rest", cipher.decrypt("1", direct)
    end

    it "decrypts envelope format payloads while in direct mode" do
      skip_without_rsa_encryption

      Karafka::App.config.encryption.stubs(:mode).returns(:envelope)
      envelope = cipher.encrypt("new format")
      Karafka::App.config.encryption.stubs(:mode).returns(:direct)

      assert_equal "new format", cipher.decrypt("1", envelope)
    end

    it "routes payloads of exactly the modulus size to the direct RSA path" do
      skip_without_rsa_encryption

      # Inherent blind spot of the size heuristic: such input cannot be told apart from a
      # direct ciphertext. Depending on the exact bytes it either raises an RSA error or -
      # when the PKCS1 v1.5 padding coincidentally validates - yields garbage. It must never
      # produce the envelope diagnostics nor the original plaintext
      Karafka::App.config.encryption.stubs(:mode).returns(:envelope)
      modulus_size = OpenSSL::PKey::RSA.new(fixture_file("rsa/public_key_1.pem")).n.num_bytes
      truncated = cipher.encrypt("sensitive").b[0, modulus_size]

      begin
        refute_equal "sensitive", cipher.decrypt("1", truncated)
      rescue OpenSSL::PKey::PKeyError => e
        refute_match(/corrupted|unsupported/, e.message)
      end
    end
  end
end
