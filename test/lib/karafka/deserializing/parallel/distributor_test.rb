# frozen_string_literal: true

describe_current do
  let(:distributor) { described_class.new }

  describe "#call" do
    context "when there is 1 message" do
      it "returns a single batch" do
        result = distributor.call(%w[a], 4)
        assert_equal [%w[a]], result
      end
    end

    context "when there are fewer messages than workers" do
      it "returns a single batch" do
        result = distributor.call(%w[a b], 4)
        assert_equal [%w[a b]], result
      end
    end

    context "when messages divide evenly across workers" do
      it "returns equal-sized batches" do
        payloads = Array.new(100) { |i| "msg_#{i}" }
        result = distributor.call(payloads, 2)

        # 2×2 = 4 chunks, but 100/50 = 2 max → 2 chunks of 50
        assert_equal 2, result.size
        assert_equal 100, result.flatten.size
        assert_equal [50, 50], result.map(&:size)
      end
    end

    context "with a large batch" do
      it "creates 2×workers chunks respecting min_payloads" do
        payloads = Array.new(1000) { |i| "msg_#{i}" }
        result = distributor.call(payloads, 4)

        # 2×4 = 8 chunks, 1000/50 = 20 max, min(8, 20) = 8
        assert_equal 8, result.size
        assert_equal 1000, result.flatten.size
      end
    end

    context "when min_payloads limits chunk count" do
      it "does not create chunks smaller than min_payloads" do
        payloads = Array.new(200) { |i| "msg_#{i}" }
        result = distributor.call(payloads, 10, min_payloads: 50)

        # 2×10 = 20 chunks, but 200/50 = 4 max → 4 chunks of 50
        assert_equal 4, result.size
        assert_operator result.map(&:size).min, :>=, 50
      end
    end

    context "with custom min_payloads" do
      it "respects the provided minimum" do
        payloads = Array.new(500) { |i| "msg_#{i}" }
        result = distributor.call(payloads, 5, min_payloads: 100)

        # 2×5 = 10 chunks, but 500/100 = 5 max → 5 chunks of 100
        assert_equal 5, result.size
        assert_operator result.map(&:size).min, :>=, 100
      end
    end

    context "when batch is very small" do
      it "returns a single batch when below min_payloads" do
        payloads = Array.new(30) { |i| "msg_#{i}" }
        result = distributor.call(payloads, 4)

        # 30/50 = 0, max(0,1) = 1 chunk
        assert_equal 1, result.size
        assert_equal 30, result.first.size
      end
    end
  end
end
