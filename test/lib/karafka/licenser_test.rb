# frozen_string_literal: true

describe_current do
  let(:prepare_and_verify) { described_class.prepare_and_verify(license_config) }

  let(:license_config) { Karafka::App.config.license.deep_dup.tap(&:configure) }

  after { remove_license }

  def remove_license
    Karafka.class_eval { remove_const(:License) } if Karafka.const_defined?(:License)
  end

  def define_license(license_module)
    remove_license
    Karafka.const_set(:License, license_module)
  end

  context "when there is no license token" do
    before do
      # Ensure License constant is not defined from previous tests
      remove_license
      license_config.token = false
    end

    it { assert_nil prepare_and_verify }

    it "expect not to change the entity" do
      entity = license_config.entity
      prepare_and_verify

      assert_equal entity, license_config.entity
    end
  end

  context "when license is loaded" do
    let(:rsa_key) { OpenSSL::PKey::RSA.new(2048) }
    let(:public_key_path) { File.join(Karafka.gem_root, "certs", "karafka-pro.pem") }
    let(:entity_name) { "Test Entity" }
    let(:token_data) { { "entity" => entity_name } }
    let(:license_module) do
      Module.new {
        class << self
          def token
          end
        end
      }
    end

    before do
      File.stubs(:read).with(public_key_path).returns(rsa_key.public_key.to_pem)

      define_license(license_module)
    end

    context "when token is valid" do
      let(:encrypted_token) { rsa_key.private_encrypt(token_data.to_json) }
      let(:base64_token) { [encrypted_token].pack("m") }

      before { license_module.stubs(:token).returns(base64_token) }

      it "decrypts the token successfully" do
        prepare_and_verify
      end

      it "sets the entity from the decrypted token" do
        prepare_and_verify

        assert_equal entity_name, license_config.entity
      end
    end

    context "when token has extra whitespace and newlines" do
      let(:encrypted_token) { rsa_key.private_encrypt(token_data.to_json) }
      let(:base64_token) { "  \n#{[encrypted_token].pack("m")}\n  " }

      before { license_module.stubs(:token).returns(base64_token) }

      it "decrypts the token successfully after formatting" do
        prepare_and_verify
      end

      it "sets the entity correctly" do
        prepare_and_verify

        assert_equal entity_name, license_config.entity
      end
    end

    context "when token is invalid base64" do
      before { license_module.stubs(:token).returns("not-valid-base64!!!") }

      it "raises InvalidLicenseTokenError" do
        assert_raises(Karafka::Errors::InvalidLicenseTokenError) { prepare_and_verify }

        assert_same false, license_config.token
      end
    end

    context "when token is encrypted with a different smaller key" do
      let(:other_key) { OpenSSL::PKey::RSA.new(1024) }
      let(:encrypted_token) { other_key.private_encrypt(token_data.to_json) }
      let(:base64_token) { [encrypted_token].pack("m") }

      before { license_module.stubs(:token).returns(base64_token) }

      it "raises InvalidLicenseTokenError" do
        assert_raises(Karafka::Errors::InvalidLicenseTokenError) { prepare_and_verify }

        assert_same false, license_config.token
      end
    end

    context "when token value is not below the key modulus" do
      let(:base64_token) { [rsa_key.n.to_s(2)].pack("m") }

      before { license_module.stubs(:token).returns(base64_token) }

      it "raises InvalidLicenseTokenError" do
        assert_raises(Karafka::Errors::InvalidLicenseTokenError) { prepare_and_verify }

        assert_same false, license_config.token
      end
    end

    context "when token is longer than the key modulus" do
      let(:base64_token) { ["\x00".b * (rsa_key.n.num_bytes + 1)].pack("m") }

      before { license_module.stubs(:token).returns(base64_token) }

      it "raises InvalidLicenseTokenError" do
        assert_raises(Karafka::Errors::InvalidLicenseTokenError) { prepare_and_verify }

        assert_same false, license_config.token
      end
    end

    context "when token contains garbage data" do
      let(:base64_token) { ["random garbage data"].pack("m") }

      before { license_module.stubs(:token).returns(base64_token) }

      it "raises InvalidLicenseTokenError" do
        assert_raises(Karafka::Errors::InvalidLicenseTokenError) { prepare_and_verify }

        assert_same false, license_config.token
      end
    end

    context "when token has been expired/revoked" do
      let(:encrypted_token) { rsa_key.private_encrypt(token_data.to_json) }
      let(:base64_token) { [encrypted_token].pack("m") }
      let(:formatted_token) { base64_token.strip.delete("\n").delete(" ") }
      let(:expired_checksum) { Digest::SHA256.hexdigest(formatted_token) }

      before do
        license_module.stubs(:token).returns(base64_token)
        File
          .stubs(:readlines)
          .with(Karafka::Licenser::EXPIRED_CHECKSUMS_LOCATION)
          .returns(["# Comment line\n", "#{expired_checksum}\n", "\n"])
      end

      it "raises ExpiredLicenseTokenError" do
        assert_raises(Karafka::Errors::ExpiredLicenseTokenError) { prepare_and_verify }
      end

      it "sets token to false" do
        assert_raises(Karafka::Errors::ExpiredLicenseTokenError) { prepare_and_verify }

        assert_same false, license_config.token
      end
    end

    context "when token is valid and not in expired list" do
      let(:encrypted_token) { rsa_key.private_encrypt(token_data.to_json) }
      let(:base64_token) { [encrypted_token].pack("m") }

      before do
        license_module.stubs(:token).returns(base64_token)
        File
          .stubs(:readlines)
          .with(Karafka::Licenser::EXPIRED_CHECKSUMS_LOCATION)
          .returns(["# Only comments\n", "different_checksum\n"])
      end

      it "validates the token successfully" do
        prepare_and_verify
      end

      it "sets the entity correctly" do
        prepare_and_verify

        assert_equal entity_name, license_config.entity
      end
    end
  end

  describe ".detect" do
    context "when License module is already fully defined by user" do
      let(:custom_token) { "custom-user-token" }
      let(:custom_version) { "1.0.0-custom" }
      let(:custom_license_module) do
        Module.new do
          class << self
            def token
              "custom-user-token"
            end

            def version
              "1.0.0-custom"
            end
          end
        end
      end

      before { define_license(custom_license_module) }

      it "does not override the user-defined License module" do
        assert_same(true, described_class.detect { true })
        assert_equal custom_token, Karafka::License.token
        assert_equal custom_version, Karafka::License.version
      end

      it "does not attempt to require or load any gem" do
        described_class.expects(:safe_load_license).never
        described_class.expects(:fallback_require_license).never

        described_class.detect { true }
      end
    end

    context "when License module is not defined" do
      before do
        # Ensure License constant is not defined
        remove_license
      end

      context "when karafka-license gem is not available" do
        before do
          # `Gem::Specification` has its own `.stubs`, so Mocha's `.expects` is used
          Gem::Specification
            .expects(:find_by_name)
            .with("karafka-license")
            .at_least_once
            .raises(Gem::MissingSpecError.new("karafka-license", Gem::Requirement.default))
          # Also stub require to raise LoadError for fallback
          described_class
            .stubs(:require)
            .with("karafka-license")
            .raises(LoadError.new("cannot load such file -- karafka-license"))
        end

        it "returns false when license cannot be loaded" do
          assert_same(false, described_class.detect { true })
        end

        it "does not yield the block" do
          yielded = false
          described_class.detect { yielded = true }

          assert_same false, yielded
        end

        it "does not define License constant" do
          described_class.detect { true }

          assert_same false, Karafka.const_defined?(:License)
        end
      end

      context "when safe_load_license succeeds" do
        let(:mock_spec) { stub(gem_dir: "/fake/gem/path") }
        let(:license_content) { "fake-license-token" }
        let(:version_content) { "1.0.0" }

        before do
          Gem::Specification
            .expects(:find_by_name)
            .with("karafka-license")
            .at_most_once
            .returns(mock_spec)
          File.stubs(:exist?).with("/fake/gem/path/lib/license.txt").returns(true)
          File.stubs(:read).with("/fake/gem/path/lib/license.txt").returns(license_content)
          File.stubs(:read).with("/fake/gem/path/lib/version.txt").returns(version_content)
        end

        it "loads license successfully without requiring gem" do
          assert_same(true, described_class.detect { true })
          assert_equal license_content, Karafka::License.token
          assert_equal version_content, Karafka::License.version
        end

        it "does not call require" do
          described_class.expects(:require).never

          described_class.detect { true }
        end

        it "raises when existing License constant is missing version" do
          stale_license = Module.new do
            class << self
              def token
                "stale-token"
              end
            end
          end
          define_license(stale_license)

          error = assert_raises(Karafka::Errors::InvalidLicenseTokenError) do
            described_class.detect { true }
          end

          assert_match(/missing required method/, error.message)
        end
      end
    end

    context "when License module exists but is missing methods" do
      let(:incomplete_license_module) { Module.new }

      before { define_license(incomplete_license_module) }

      it "raises InvalidLicenseTokenError listing missing methods" do
        error = assert_raises(Karafka::Errors::InvalidLicenseTokenError) do
          described_class.detect { true }
        end

        assert_match(/missing required method\(s\): #token, #version/, error.message)
      end
    end
  end

  describe ".expired?" do
    let(:token) { "test-token-content" }
    let(:token_checksum) { Digest::SHA256.hexdigest(token) }

    context "when token checksum is in the expired list" do
      before do
        File
          .stubs(:readlines)
          .with(Karafka::Licenser::EXPIRED_CHECKSUMS_LOCATION)
          .returns(["#{token_checksum}\n"])
      end

      it "returns true" do
        assert_same true, described_class.send(:expired?, token)
      end
    end

    context "when token checksum is not in the expired list" do
      before do
        File
          .stubs(:readlines)
          .with(Karafka::Licenser::EXPIRED_CHECKSUMS_LOCATION)
          .returns(["different_checksum\n"])
      end

      it "returns false" do
        assert_same false, described_class.send(:expired?, token)
      end
    end
  end

  describe ".expired_checksums" do
    context "with valid checksums" do
      before do
        File
          .stubs(:readlines)
          .with(Karafka::Licenser::EXPIRED_CHECKSUMS_LOCATION)
          .returns(["checksum1\n", "checksum2\n"])
      end

      it "returns a set of checksums" do
        result = described_class.send(:expired_checksums)

        assert_kind_of Set, result
        assert_includes result, "checksum1"
        assert_includes result, "checksum2"
      end
    end

    context "with comments and empty lines" do
      before do
        File
          .stubs(:readlines)
          .with(Karafka::Licenser::EXPIRED_CHECKSUMS_LOCATION)
          .returns(
            [
              "# This is a comment\n",
              "\n",
              "checksum1\n",
              "  \n",
              "# Another comment\n",
              "checksum2\n"
            ]
          )
      end

      it "ignores comments and empty lines" do
        result = described_class.send(:expired_checksums)

        assert_equal 2, result.size
        assert_includes result, "checksum1"
        assert_includes result, "checksum2"
        refute_includes result, "# This is a comment"
        refute_includes result, ""
      end
    end
  end
end
