# frozen_string_literal: true

describe_current do
  let(:validation) { described_class.new.call(config) }

  let(:config) do
    {
      deserializers: {
        active: true,
        payload: payload_deserializer,
        headers: headers_deserializer,
        key: key_deserializer,
        parallel: false
      }
    }
  end

  let(:payload_deserializer) { ->(payload) { payload } }
  let(:headers_deserializer) { ->(headers) { headers } }
  let(:key_deserializer) { ->(key) { key } }

  context "when config is valid" do
    it { assert_predicate validation, :success? }
  end

  context "when active is not true" do
    before { config[:deserializers][:active] = false }

    it { refute_predicate validation, :success? }
  end

  context "when payload deserializer does not respond to call" do
    before { config[:deserializers][:payload] = "not_a_proc" }

    it { refute_predicate validation, :success? }
  end

  context "when headers deserializer does not respond to call" do
    before { config[:deserializers][:headers] = "not_a_proc" }

    it { refute_predicate validation, :success? }
  end

  context "when key deserializer does not respond to call" do
    before { config[:deserializers][:key] = "not_a_proc" }

    it { refute_predicate validation, :success? }
  end

  context "when parallel is not a boolean" do
    before { config[:deserializers][:parallel] = "yes" }

    it { refute_predicate validation, :success? }

    it "reports the parallel format error" do
      assert_equal({ "deserializers.parallel": "must be true or false" }, validation.errors)
    end
  end
end
