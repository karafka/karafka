# frozen_string_literal: true

describe_current do
  let(:proxy) { described_class.new(consumer) }

  let(:consumer) { Rdkafka::Config.new(subscription_group.kafka).consumer }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:wrapped_object) { consumer }
  let(:all_down_error) { Rdkafka::RdkafkaError.new(-187) }
  let(:destroy_broker_error) { Rdkafka::RdkafkaError.new(-137) }
  let(:calls) { [] }

  after { consumer.close }

  describe "#initialize" do
    context "when the given object is not a proxy" do
      it "expect to wrap the provided object" do
        assert_equal wrapped_object, proxy.wrapped
      end
    end

    context "when the given object is a proxy" do
      let(:wrapped_object) { described_class.new(consumer) }

      it "expect wrap the underlying object of the provided proxy" do
        assert_equal wrapped_object.wrapped, proxy.wrapped
      end
    end
  end

  describe "#query_watermark_offsets" do
    let(:topic) { "test_topic" }
    let(:partition) { 0 }
    let(:result) { [1, 2] }

    before do
      wrapped_object
        .stubs(:query_watermark_offsets)
        .with(topic, partition, 5_000)
        .returns(result)
    end

    it "expect to delegate to the wrapped object" do
      assert_equal result, proxy.query_watermark_offsets(topic, partition)
    end

    context "when an all_brokers_down error occurs" do
      before do
        wrapped_object
          .stubs(:query_watermark_offsets)
          .with { |*args| calls << args }
          .raises(all_down_error)
      end

      it "retries up to the max attempts and then raises the error" do
        error = assert_raises(Rdkafka::RdkafkaError) do
          proxy.query_watermark_offsets(topic, partition)
        end

        assert_match(/all_brokers_down/, error.message)
        assert_equal 3 + 1, calls.size
      end
    end

    context "when a destroy_broker error occurs once" do
      before do
        wrapped_object
          .stubs(:query_watermark_offsets)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
          .then
          .returns(result)
      end

      it "retries and returns the result" do
        assert_equal result, proxy.query_watermark_offsets(topic, partition)
        assert_equal 2, calls.size
      end
    end

    context "when a destroy_broker error keeps occurring" do
      before do
        wrapped_object
          .stubs(:query_watermark_offsets)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
      end

      it "retries up to the max attempts and then raises the same error" do
        error = assert_raises(Rdkafka::RdkafkaError) do
          proxy.query_watermark_offsets(topic, partition)
        end

        assert_match(/destroy_broker/, error.message)
        assert_equal 3 + 1, calls.size
      end
    end
  end

  describe "#read_partition_offsets" do
    let(:specs) { { "test_topic" => [{ partition: 0, offset: :latest }] } }
    let(:offsets) { [{ topic: "test_topic", partition: 0, offset: 10 }] }
    let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListOffsetsHandle) }
    let(:report) do
      stub(offsets: offsets).responds_like_instance_of(Rdkafka::Admin::ListOffsetsReport)
    end

    before do
      wrapped_object
        .stubs(:list_offsets)
        .with(specs, isolation_level: nil)
        .returns(handle)

      handle.stubs(:wait).with(max_wait_timeout_ms: 5_000).returns(report)
    end

    it "expect to resolve the batched query and return the offsets" do
      assert_equal offsets, proxy.read_partition_offsets(specs)
    end

    it "expect to resolve all the requested partitions with one batched query" do
      wrapped_object
        .stubs(:list_offsets)
        .with { |*args| args == [specs, { isolation_level: nil }] && calls << args }
        .returns(handle)

      proxy.read_partition_offsets(specs)

      assert_equal 1, calls.size
    end

    context "when an isolation level is provided" do
      let(:isolation_level) { Karafka::Admin::IsolationLevels::READ_COMMITTED }

      before do
        wrapped_object
          .stubs(:list_offsets)
          .with { |*args| args == [specs, { isolation_level: isolation_level }] && calls << args }
          .returns(handle)
      end

      it "expect to forward it to the wrapped object" do
        proxy.read_partition_offsets(specs, isolation_level: isolation_level)

        refute_empty calls
      end
    end

    context "when the batched query times out" do
      before do
        wrapped_object
          .stubs(:list_offsets)
          .with { |*args| calls << args }
          .returns(handle)

        handle.stubs(:wait).raises(Rdkafka::AbstractHandle::WaitTimeoutError)
      end

      it "expect to surface it as a timed out error and retry up to the max attempts" do
        error = assert_raises(Rdkafka::RdkafkaError) { proxy.read_partition_offsets(specs) }

        assert_match(/timed_out/, error.message)
        assert_equal 3 + 1, calls.size
      end
    end

    context "when an all_brokers_down error occurs" do
      before do
        wrapped_object
          .stubs(:list_offsets)
          .with { |*args| calls << args }
          .raises(all_down_error)
      end

      it "retries up to the max attempts and then raises the error" do
        error = assert_raises(Rdkafka::RdkafkaError) { proxy.read_partition_offsets(specs) }

        assert_match(/all_brokers_down/, error.message)
        assert_equal 3 + 1, calls.size
      end
    end

    context "when a destroy_broker error occurs once" do
      before do
        wrapped_object
          .stubs(:list_offsets)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
          .then
          .returns(handle)
      end

      it "retries and returns the offsets" do
        assert_equal offsets, proxy.read_partition_offsets(specs)
        assert_equal 2, calls.size
      end
    end
  end

  describe "#offsets_for_times" do
    let(:tpl) { mock("tpl") }
    let(:result) { mock("result") }

    before do
      wrapped_object.stubs(:offsets_for_times).with(tpl, 5_000).returns(result)
    end

    it "expect to delegate to the wrapped object" do
      assert_equal result, proxy.offsets_for_times(tpl)
    end

    context "when an all_brokers_down error occurs" do
      before do
        wrapped_object
          .stubs(:offsets_for_times)
          .with { |*args| calls << args }
          .raises(all_down_error)
      end

      it "expect to retry up to the max attempts and then raises the error" do
        error = assert_raises(Rdkafka::RdkafkaError) { proxy.offsets_for_times(tpl) }

        assert_match(/all_brokers_down/, error.message)
        assert_equal 3 + 1, calls.size
      end
    end

    context "when a destroy_broker error occurs once" do
      before do
        wrapped_object
          .stubs(:offsets_for_times)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
          .then
          .returns(result)
      end

      it "retries and returns the result" do
        assert_equal result, proxy.offsets_for_times(tpl)
        assert_equal 2, calls.size
      end
    end
  end

  describe "#committed" do
    let(:result) { mock("result") }

    before do
      wrapped_object.stubs(:committed).with(nil, 5_000).returns(result)
    end

    it "expect to delegate to the wrapped object" do
      assert_equal result, proxy.committed
    end

    context "when an all_brokers_down error occurs" do
      before do
        wrapped_object
          .stubs(:committed)
          .with { |*args| calls << args }
          .raises(all_down_error)
      end

      it "expect to retry up to the max attempts and then raises the error" do
        error = assert_raises(Rdkafka::RdkafkaError) { proxy.committed }

        assert_match(/all_brokers_down/, error.message)
        assert_equal 3 + 1, calls.size
      end
    end

    context "when a destroy_broker error occurs once" do
      before do
        wrapped_object
          .stubs(:committed)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
          .then
          .returns(result)
      end

      it "retries and returns the result" do
        assert_equal result, proxy.committed
        assert_equal 2, calls.size
      end
    end
  end

  describe "#store_offset" do
    # Minitest reserves `message` and `metadata`
    let(:stored_message) { stub.responds_like_instance_of(Karafka::Messages::Message) }
    let(:offset_metadata) { "metadata" }

    context "when storing the offset is successful" do
      before do
        wrapped_object
          .stubs(:store_offset)
          .with(stored_message, offset_metadata)
          .returns(true)
      end

      it "returns true" do
        assert_same true, proxy.store_offset(stored_message, offset_metadata)
      end
    end

    context "when an assignment_lost error occurs" do
      let(:assignment_lost_error) { Rdkafka::RdkafkaError.new(-142) }

      before do
        wrapped_object
          .stubs(:store_offset)
          .with(stored_message, offset_metadata)
          .raises(assignment_lost_error)
      end

      it "returns false" do
        assert_same false, proxy.store_offset(stored_message, offset_metadata)
      end
    end

    context "when a state error occurs" do
      let(:state_error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }

      before do
        wrapped_object
          .stubs(:store_offset)
          .with(stored_message, offset_metadata)
          .raises(state_error)
      end

      it "returns false" do
        assert_same false, proxy.store_offset(stored_message, offset_metadata)
      end
    end

    context "when another RdkafkaError occurs" do
      let(:other_error) { Rdkafka::RdkafkaError.new(-1) }

      before do
        wrapped_object
          .stubs(:store_offset)
          .with(stored_message, offset_metadata)
          .raises(other_error)
      end

      it "raises the error" do
        assert_raises(Rdkafka::RdkafkaError) do
          proxy.store_offset(stored_message, offset_metadata)
        end
      end
    end
  end

  describe "#commit_offsets" do
    context "when committing offsets asynchronously" do
      before do
        wrapped_object.stubs(:commit).with(nil, true).returns(true)
      end

      it "returns true" do
        assert_same true, proxy.commit_offsets
      end
    end

    context "when committing offsets synchronously" do
      before do
        wrapped_object.stubs(:commit).with(nil, false).returns(true)
      end

      it "returns true" do
        assert_same true, proxy.commit_offsets(async: false)
      end
    end

    context "when an assignment_lost error occurs" do
      let(:error) { Rdkafka::RdkafkaError.new(-142) }

      before do
        wrapped_object.stubs(:commit).raises(error)
      end

      it "returns false" do
        assert_same false, proxy.commit_offsets
      end
    end

    context "when an unknown_member_id error occurs" do
      let(:error) { Rdkafka::RdkafkaError.new(25) }

      before do
        wrapped_object.stubs(:commit).raises(error)
      end

      it "returns false" do
        assert_same false, proxy.commit_offsets
      end
    end

    context "when a no_offset error occurs" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__NO_OFFSET) }

      before do
        wrapped_object.stubs(:commit).raises(error)
      end

      it "returns true" do
        assert_same true, proxy.commit_offsets
      end
    end

    context "when a coordinator_load_in_progress error occurs" do
      let(:error) { Rdkafka::RdkafkaError.new(14) }

      before do
        wrapped_object
          .stubs(:commit)
          .with { |*args| calls << args }
          .raises(error)
          .then
          .returns(true)
      end

      it "retries once and then succeeds" do
        assert_same true, proxy.commit_offsets
        assert_equal 2, calls.size
      end
    end

    context "when the consumer group generation changes" do
      let(:commit_config) { Karafka::App.config.internal.connection.proxy.commit }
      let(:generation_config) { commit_config.generation }
      let(:original_wait_time) { commit_config.wait_time }
      let(:original_max_wait_time) { generation_config.max_wait_time }
      let(:original_retryable_errors) { generation_config.retryable_errors }
      let(:illegal_generation) { Rdkafka::RdkafkaError.new(22) }
      let(:unknown_member_id) { Rdkafka::RdkafkaError.new(25) }
      let(:rebalance_in_progress) { Rdkafka::RdkafkaError.new(27) }
      let(:no_offset) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__NO_OFFSET) }
      let(:checks) { [] }

      before do
        original_wait_time
        original_max_wait_time
        original_retryable_errors
        commit_config.wait_time = 1
      end

      after do
        commit_config.wait_time = original_wait_time
        generation_config.max_wait_time = original_max_wait_time
        generation_config.retryable_errors = original_retryable_errors
      end

      def commit_results(*results)
        stub = wrapped_object.stubs(:commit).with { |*args| calls << args }

        results.each_with_index do |result, index|
          stub = stub.then if index.positive?
          stub = result.is_a?(Exception) ? stub.raises(result) : stub.returns(result)
        end
      end

      def commit(*owned, async: false)
        proxy.commit_offsets(async: async) do
          checks << true
          owned.fetch(checks.size - 1)
        end
      end

      it "retries a sync commit while the partition is owned" do
        commit_results(illegal_generation, nil)

        assert_same true, commit(true, true)
        assert_equal [[nil, false], [nil, false]], calls
      end

      it "keeps retrying until the new generation is assigned" do
        commit_results(illegal_generation, rebalance_in_progress, nil)

        assert_same true, commit(true, true, true)
        assert_equal 3, calls.size
      end

      it "returns false without a retry when the partition is lost" do
        commit_results(illegal_generation, nil)

        assert_same false, commit(false)
        assert_equal 1, calls.size
      end

      it "returns false when the partition is lost before the retry succeeds" do
        commit_results(illegal_generation, nil)

        assert_same false, commit(true, false)
        assert_equal 2, calls.size
      end

      it "returns false when the partition is lost and the retry has nothing to commit" do
        commit_results(illegal_generation, no_offset)

        assert_same false, commit(true, false)
      end

      it "returns true when the partition is owned and the retry has nothing to commit" do
        commit_results(illegal_generation, no_offset)

        assert_same true, commit(true, true)
      end

      it "returns false when the retry reports a lost assignment" do
        commit_results(illegal_generation, unknown_member_id)

        assert_same false, commit(true)
        assert_equal 2, calls.size
      end

      it "raises when the attempts end while the partition is still owned" do
        commit_results(illegal_generation)

        error = assert_raises(Rdkafka::RdkafkaError) { commit(true, true, true, true) }

        assert_equal :illegal_generation, error.code
        assert_equal commit_config.max_attempts + 1, calls.size
      end

      it "splits a long wait into short steps with the same total" do
        waits = []
        commit_config.wait_time = 250
        described_class.any_instance.stubs(:sleep).with { |time| waits << time }
        commit_results(illegal_generation)

        assert_raises(Rdkafka::RdkafkaError) { commit(*Array.new(10, true)) }

        assert_equal 9, waits.size
        assert_operator waits.max, :<=, 0.1
        assert_in_delta 0.75, waits.sum
      end

      it "uses the configured longest wait" do
        waits = []
        commit_config.wait_time = 250
        generation_config.max_wait_time = 50
        described_class.any_instance.stubs(:sleep).with { |time| waits << time }
        commit_results(illegal_generation)

        assert_raises(Rdkafka::RdkafkaError) { commit(*Array.new(16, true)) }

        assert_equal [0.05] * 15, waits
      end

      it "does not wait longer than the wait time when the longest wait is bigger" do
        waits = []
        commit_config.wait_time = 250
        generation_config.max_wait_time = 1_000
        described_class.any_instance.stubs(:sleep).with { |time| waits << time }
        commit_results(illegal_generation)

        assert_raises(Rdkafka::RdkafkaError) { commit(*Array.new(4, true)) }

        assert_equal [0.25] * 3, waits
      end

      [[], %i[rebalance_in_progress], %i[timed_out]].each do |retryable_errors|
        it "raises when illegal_generation repeats and the retryable errors are #{retryable_errors}" do
          generation_config.retryable_errors = retryable_errors
          commit_results(illegal_generation)

          error = assert_raises(Rdkafka::RdkafkaError) { commit(*Array.new(4, true)) }

          assert_equal :illegal_generation, error.code
          assert_equal commit_config.max_attempts + 1, calls.size
        end
      end

      it "raises an error that is not configured as retryable after illegal_generation" do
        generation_config.retryable_errors = []
        commit_results(illegal_generation, rebalance_in_progress, nil)

        error = assert_raises(Rdkafka::RdkafkaError) { commit(true, true, true) }

        assert_equal :rebalance_in_progress, error.code
        assert_equal 2, calls.size
      end

      it "still retries when there is no wait time" do
        commit_config.wait_time = 0
        commit_results(illegal_generation, nil)

        assert_same true, commit(true, true)
      end

      it "does not retry without an ownership check" do
        commit_results(illegal_generation, nil)

        assert_same false, proxy.commit_offsets(async: false)
        assert_equal 1, calls.size
      end

      it "does not retry an async commit" do
        commit_results(illegal_generation, nil)

        assert_same false, commit(true, true, async: true)
        assert_equal 1, calls.size
      end

      it "raises rebalance_in_progress that did not follow illegal_generation" do
        commit_results(rebalance_in_progress, nil)

        error = assert_raises(Rdkafka::RdkafkaError) { commit(true, true) }

        assert_equal :rebalance_in_progress, error.code
        assert_equal 1, calls.size
      end

      it "does not check the ownership when the first commit works" do
        commit_results(nil)

        assert_same true, commit
        assert_empty checks
      end
    end

    context "when a destroy_broker error occurs once" do
      before do
        wrapped_object
          .stubs(:commit)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
          .then
          .returns(true)
      end

      it "retries and returns true" do
        assert_same true, proxy.commit_offsets
        assert_equal 2, calls.size
      end
    end

    context "when another RdkafkaError occurs" do
      let(:other_error) { Rdkafka::RdkafkaError.new(13) }

      before do
        wrapped_object.stubs(:commit).raises(other_error)
      end

      it "raises the error" do
        assert_raises(Rdkafka::RdkafkaError) { proxy.commit_offsets }
      end
    end
  end

  describe "#lag" do
    let(:tpl) { mock("tpl") }
    let(:result) { mock("result") }

    before do
      wrapped_object.stubs(:lag).with(tpl, 5_000).returns(result)
    end

    it "expect to delegate to the wrapped object" do
      assert_equal result, proxy.lag(tpl)
    end

    context "when a destroy_broker error occurs once" do
      before do
        wrapped_object
          .stubs(:lag)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
          .then
          .returns(result)
      end

      it "retries and returns the result" do
        assert_equal result, proxy.lag(tpl)
        assert_equal 2, calls.size
      end
    end
  end

  describe "#metadata" do
    let(:result) { mock("result") }

    before do
      wrapped_object.stubs(:metadata).with(nil, 10_000).returns(result)
    end

    it "expect to delegate to the wrapped object" do
      assert_equal result, proxy.metadata
    end

    context "when a destroy_broker error occurs once" do
      before do
        wrapped_object
          .stubs(:metadata)
          .with { |*args| calls << args }
          .raises(destroy_broker_error)
          .then
          .returns(result)
      end

      it "retries and returns the result" do
        assert_equal result, proxy.metadata
        assert_equal 2, calls.size
      end
    end
  end
end
