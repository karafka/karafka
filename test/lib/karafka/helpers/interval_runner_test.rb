# frozen_string_literal: true

describe_current do
  let(:runner) { described_class.new(interval: 500) { buffer << true } }

  let(:buffer) { [] }

  context "when we run it for the first time" do
    it do
      assert_equal 0, buffer.size
      runner.call
      assert_equal 1, buffer.size
    end
  end

  context "when consecutive calls within time window" do
    before { runner.call }

    it do
      assert_equal 1, buffer.size
      100.times { runner.call }
      assert_equal 1, buffer.size
    end
  end

  context "when running after reset" do
    before do
      runner.call
      runner.reset
    end

    it do
      assert_equal 1, buffer.size
      runner.call
      assert_equal 2, buffer.size
    end
  end

  context "when running after the window" do
    before do
      runner.call
      sleep(0.5)
    end

    it do
      assert_equal 1, buffer.size
      runner.call
      assert_equal 2, buffer.size
    end
  end

  context "when using call! method" do
    context "when it is for the first time" do
      it do
        assert_equal 0, buffer.size
        runner.call!
        assert_equal 1, buffer.size
      end
    end

    context "when called consecutively within time window" do
      it "executes the block each time" do
        assert_equal 0, buffer.size
        3.times { runner.call! }
        assert_equal 3, buffer.size
      end
    end

    context "when called after a regular call within time window" do
      before { runner.call }

      it "executes the block bypassing interval restriction" do
        assert_equal 1, buffer.size
        runner.call!
        assert_equal 2, buffer.size
      end
    end

    context "when regular call is made after call!" do
      before { runner.call! }

      it "does not execute due to interval restriction" do
        assert_equal 1, buffer.size
        runner.call
        assert_equal 1, buffer.size
      end
    end

    context "when call! is used after regular call and before interval expires" do
      before do
        runner.call
        # Ensure we're still within the interval window
        sleep(0.1) # Less than the 500ms interval
      end

      it "executes immediately bypassing the interval" do
        assert_equal 1, buffer.size
        runner.call!
        assert_equal 2, buffer.size
      end
    end
  end

  context "when call forwards arguments to the block" do
    let(:runner) { described_class.new(interval: 500) { |**opts| buffer << opts } }

    it "forwards keyword arguments" do
      runner.call(safe: true)
      assert_equal [{ safe: true }], buffer
    end

    it "forwards no arguments when none provided" do
      runner.call
      assert_equal [{}], buffer
    end

    it "does not forward arguments when within interval" do
      runner.call(first: true)
      runner.call(second: true)
      assert_equal [{ first: true }], buffer
    end
  end
end
