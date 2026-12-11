# frozen_string_literal: true

require "karafka/active_job/current_attributes"

describe_current do
  let(:wrapper) { described_class.new(job_hash) }

  let(:job_hash) do
    {
      "job_class" => "SomeJob",
      "job_id" => "12345",
      "arguments" => [1, 2, 3],
      "queue_name" => "default",
      "cattr_0" => { "user_id" => 123 },
      "cattr_1" => { "request_id" => "abc-def" }
    }
  end

  describe "#initialize" do
    it "stores the job hash" do
      assert_equal job_hash, wrapper.instance_variable_get(:@job_hash)
    end
  end

  describe "#serialize" do
    it "returns the job hash unchanged" do
      assert_equal job_hash, wrapper.serialize
    end

    it "returns the same object instance" do
      assert_same job_hash, wrapper.serialize
    end

    it "includes current attributes in the hash" do
      result = wrapper.serialize
      assert_equal({ "user_id" => 123 }, result["cattr_0"])
      assert_equal({ "request_id" => "abc-def" }, result["cattr_1"])
    end

    context "when called multiple times" do
      it "returns the same hash each time" do
        first_result = wrapper.serialize
        second_result = wrapper.serialize

        assert_equal first_result, second_result
        assert_same first_result, second_result
      end
    end
  end

  describe "thread safety" do
    it "can be used from multiple threads without issues" do
      results = []
      mutex = Mutex.new
      # Built before the threads start, as `let` is not thread-safe
      base_hash = job_hash

      threads = Array.new(10) do |i|
        Thread.new do
          local_hash = base_hash.merge("thread_id" => i)
          local_wrapper = described_class.new(local_hash)
          result = local_wrapper.serialize

          mutex.synchronize { results << result }
        end
      end

      threads.each(&:join)

      assert_equal 10, results.size
      assert_equal (0..9).to_a, results.map { |r| r["thread_id"] }.sort
    end
  end

  describe "minimal interface" do
    it "only implements the serialize method" do
      public_methods = wrapper.public_methods(false)
      assert_equal [:serialize], public_methods.sort
    end
  end
end
