# frozen_string_literal: true

describe_current do
  describe "#async_call" do
    let(:async_executor) do
      Class.new do
        include Karafka::Helpers::Async

        attr_reader :thread_id

        def call
          @thread_id = Thread.current.object_id
        end
      end.new
    end

    # The easiest way to check it is to run the code and save object id
    it "expect to run call async" do
      async_executor.async_call("name")
      async_executor.join

      assert_equal "name", async_executor.name
      refute_equal Thread.current.object_id, async_executor.thread_id
    end
  end
end
