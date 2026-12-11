# frozen_string_literal: true

describe_current do
  # Minitest reserves `metadata`
  let(:message_metadata) { described_class.new }

  let(:rand_value) { rand }

  %w[
    timestamp
    raw_headers
    raw_key
    offset
    deserializers
    partition
    received_at
    topic
  ].each do |attribute|
    describe "##{attribute}" do
      before { message_metadata[attribute] = rand_value }

      it { assert_equal rand_value, message_metadata.public_send(attribute) }
    end
  end

  context "when deserializing raw components" do
    let(:message_metadata) do
      described_class.new(
        deserializers: deserializers,
        raw_key: raw_key,
        raw_headers: raw_headers
      )
    end

    let(:key_deserializer_proc) { ->(metadata) { "deserialized_#{metadata.raw_key}" } }
    let(:raw_key) { "test_key" }
    let(:raw_headers) { { "content-type" => "text/plain" } }

    let(:headers_deserializer_proc) do
      ->(metadata) { metadata.raw_headers.transform_keys(&:to_sym).transform_values(&:upcase) }
    end

    let(:deserializers) do
      Karafka::Routing::Features::ConsumerGroups::Deserializers::Config.new(
        key: key_deserializer_proc,
        headers: headers_deserializer_proc
      )
    end

    describe "#key" do
      it "returns the deserialized key using the provided deserializer" do
        assert_equal "deserialized_test_key", message_metadata.key
      end

      it "memoizes the deserialized key" do
        key_deserializer_proc.expects(:call).once.returns("deserialized_test_key")

        2.times { message_metadata.key }
      end

      context "when the deserialized key is nil (keyless message)" do
        let(:raw_key) { nil }
        let(:key_deserializer_proc) { ->(metadata) { metadata.raw_key } }

        it "returns nil and memoizes the falsy result" do
          key_deserializer_proc.expects(:call).once.returns(nil)

          assert_nil message_metadata.key

          2.times { message_metadata.key }
        end
      end

      context "when the deserialized key is false" do
        let(:key_deserializer_proc) { ->(_metadata) { false } }

        it "returns false and memoizes the falsy result" do
          key_deserializer_proc.expects(:call).once.returns(false)

          assert_same false, message_metadata.key

          2.times { message_metadata.key }
        end
      end

      context "when the deserializer raises" do
        let(:key_deserializer_proc) do
          calls = 0

          lambda do |metadata|
            calls += 1

            raise "boom" if calls == 1

            "deserialized_#{metadata.raw_key}"
          end
        end

        it "does not cache the error and retries on the next access" do
          error = assert_raises(RuntimeError) { message_metadata.key }
          assert_equal "boom", error.message
          assert_equal "deserialized_test_key", message_metadata.key
        end
      end
    end

    describe "#headers" do
      it "returns the deserialized headers using the provided deserializer" do
        assert_equal({ "content-type": "TEXT/PLAIN" }, message_metadata.headers)
      end

      it "memoizes the deserialized headers" do
        headers_deserializer_proc.expects(:call).once.returns({ "content-type": "TEXT/PLAIN" })

        2.times { message_metadata.headers }
      end

      context "when the deserialized headers are nil" do
        let(:headers_deserializer_proc) { ->(_metadata) {} }

        it "returns nil and memoizes the falsy result" do
          headers_deserializer_proc.expects(:call).once.returns(nil)

          assert_nil message_metadata.headers

          2.times { message_metadata.headers }
        end
      end
    end
  end
end
