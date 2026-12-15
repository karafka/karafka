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

      it { assert_raises(Karafka::Errors::InvalidConfigurationError) { validation } }
    end
  end
end
