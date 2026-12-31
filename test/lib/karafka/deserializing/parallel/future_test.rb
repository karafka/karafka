# frozen_string_literal: true

describe_current do
  before do
    unless RUBY_VERSION >= "4.0" && defined?(Ractor::Port)
      skip "Requires Ruby 4.0+ with Ractor::Port"
    end
  end

  # 2 batches, total 3 messages
  let(:future) { described_class.new(result_port, batch_count, total) }

  let(:receives) { [] }
  let(:result_port) { stub.responds_like_instance_of(Ractor::Port) }
  let(:batch_count) { 2 }
  let(:total) { 3 }

  describe "#retrieve" do
    context "when results are available" do
      before do
        result_port.stubs(:receive).with { |*args| receives << args }.returns(
          { offset: 0, results: %w[result1 result2] },
          { offset: 2, results: ["result3"] }
        )
      end

      it "collects results from result_port" do
        future.retrieve

        assert_equal 2, receives.size
      end

      it "returns results array in original order" do
        results = future.retrieve

        assert_equal "result1", results[0]
        assert_equal "result2", results[1]
        assert_equal "result3", results[2]
      end
    end

    context "when called multiple times" do
      before do
        result_port.stubs(:receive).with { |*args| receives << args }.returns(
          { offset: 0, results: %w[result1 result2] },
          { offset: 2, results: ["result3"] }
        )
      end

      it "only retrieves once" do
        future.retrieve
        future.retrieve

        # Should only call receive twice (once for each batch), not four times
        assert_equal 2, receives.size
      end

      it "returns cached results on subsequent calls" do
        first_results = future.retrieve
        second_results = future.retrieve

        assert_equal second_results, first_results
      end
    end

    context "when results contain errors" do
      let(:error_marker) { Karafka::Deserializing::Parallel::DESERIALIZATION_ERROR }

      before do
        result_port.stubs(:receive).with { |*args| receives << args }.returns(
          { offset: 0, results: [error_marker, "result2"] },
          { offset: 2, results: ["result3"] }
        )
      end

      it "includes error markers in results array" do
        results = future.retrieve

        assert_same error_marker, results[0]
        assert_equal "result2", results[1]
        assert_equal "result3", results[2]
      end
    end

    context "when results arrive out of order" do
      before do
        # Results arrive in reverse order
        result_port.stubs(:receive).with { |*args| receives << args }.returns(
          { offset: 2, results: ["result3"] },
          { offset: 0, results: %w[result1 result2] }
        )
      end

      it "correctly orders results by offset" do
        results = future.retrieve

        assert_equal "result1", results[0]
        assert_equal "result2", results[1]
        assert_equal "result3", results[2]
      end
    end
  end
end
