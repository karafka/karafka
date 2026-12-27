# frozen_string_literal: true

describe_current do
  let(:validator_class) do
    Class.new(described_class) do
      configure do |config|
        config.error_messages = YAML.safe_load_file(
          File.join(Karafka.gem_root, "config", "locales", "errors.yml")
        ).fetch("en").fetch("validations").fetch("test")
      end

      required(:id) { |id| id.is_a?(String) }
    end
  end

  describe "#validate!" do
    let(:validation) { validator_class.new.validate!(data) }

    context "when data is valid" do
      let(:data) { { id: "1" } }

      it { validation }
    end

    context "when data is not valid" do
      let(:data) { { id: 1 } }

      it "raises InvalidConfigurationError itself, not a subclass" do
        error = assert_raises(Karafka::Errors::InvalidConfigurationError) { validation }
        assert_same Karafka::Errors::InvalidConfigurationError, error.class
      end
    end

    context "when an error class is given" do
      let(:data) { { id: 1 } }
      let(:validation) { validator_class.new.validate!(data, Karafka::Errors::InvalidArgumentError) }

      it { assert_raises(Karafka::Errors::InvalidArgumentError) { validation } }
    end
  end
end
