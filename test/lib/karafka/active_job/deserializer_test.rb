# frozen_string_literal: true

describe_current do
  let(:deserializer) { described_class.new }

  let(:job) do
    stub(
      serialize: {
        "job_class" => "TestJob",
        "job_id" => "123",
        "arguments" => [1, 2, "test"]
      }
    ).responds_like_instance_of(ActiveJob::Base)
  end

  let(:job_hash) do
    {
      "job_class" => "TestJob",
      "job_id" => "123",
      "arguments" => [1, 2, "test"]
    }
  end

  describe "#serialize" do
    it "serializes the job to JSON" do
      result = deserializer.serialize(job)
      assert_kind_of String, result
      parsed = JSON.parse(result)
      assert_equal "TestJob", parsed["job_class"]
      assert_equal "123", parsed["job_id"]
      assert_equal [1, 2, "test"], parsed["arguments"]
    end

    it "returns a valid JSON string" do
      result = deserializer.serialize(job)
      assert_kind_of Hash, JSON.parse(result)
    end
  end

  describe "#deserialize" do
    let(:raw_payload) { ActiveSupport::JSON.encode(job_hash) }
    # Minitest reserves `message`
    let(:job_message) do
      stub(raw_payload: raw_payload).responds_like_instance_of(Karafka::Messages::Message)
    end

    it "deserializes the message payload into a job hash" do
      result = deserializer.deserialize(job_message)
      assert_kind_of Hash, result
      assert_equal "TestJob", result["job_class"]
      assert_equal "123", result["job_id"]
      assert_equal [1, 2, "test"], result["arguments"]
    end

    it "returns the same structure as the input job hash" do
      result = deserializer.deserialize(job_message)
      assert_equal job_hash, result
    end
  end

  describe "round-trip serialization" do
    it "preserves job data through serialize and deserialize cycle" do
      serialized = deserializer.serialize(job)
      job_message = stub(raw_payload: serialized).responds_like_instance_of(Karafka::Messages::Message)
      deserialized = deserializer.deserialize(job_message)

      assert_equal "TestJob", deserialized["job_class"]
      assert_equal "123", deserialized["job_id"]
      assert_equal [1, 2, "test"], deserialized["arguments"]
    end
  end
end
