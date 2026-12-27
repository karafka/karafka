# frozen_string_literal: true

describe_current do
  let(:calls) { [] }

  # Rails executor / reloader stand-in: records its name on each wrap and yields
  let(:fake_wrapper_class) do
    Class.new do
      def initialize(name, calls)
        @name = name
        @calls = calls
      end

      def wrap
        @calls << @name
        yield
      end
    end
  end

  let(:executor) { fake_wrapper_class.new(:executor, calls) }
  let(:reloader) { fake_wrapper_class.new(:reloader, calls) }
  let(:wrapper) { described_class.new(executor, reloader) }
  let(:original_consumer_persistence) { Karafka::App.config.consumer_persistence }

  before do
    original_consumer_persistence
  end

  after do
    Karafka::App.config.consumer_persistence = original_consumer_persistence
  end

  describe "#wrap" do
    context "when consumer persistence is on" do
      before { Karafka::App.config.consumer_persistence = true }

      it "uses only the executor" do
        wrapper.wrap { nil }

        assert_equal [:executor], calls
      end
    end

    context "when consumer persistence is off" do
      before { Karafka::App.config.consumer_persistence = false }

      it "uses only the reloader" do
        wrapper.wrap { nil }

        assert_equal [:reloader], calls
      end
    end

    context "when consumer persistence is turned off after the wrapper was built" do
      before { Karafka::App.config.consumer_persistence = true }

      it "uses the reloader" do
        wrapper = described_class.new(executor, reloader)
        Karafka::App.config.consumer_persistence = false
        wrapper.wrap { nil }

        assert_equal [:reloader], calls
      end
    end

    context "when consumer persistence changes between two calls" do
      before { Karafka::App.config.consumer_persistence = true }

      it "follows the current value on each call" do
        wrapper = described_class.new(executor, reloader)
        wrapper.wrap { nil }
        Karafka::App.config.consumer_persistence = false
        wrapper.wrap { nil }

        assert_equal %i[executor reloader], calls
      end
    end

    it "returns the result of the wrapped block" do
      assert_equal :done, wrapper.wrap { :done }
    end

    it "raises errors from the wrapped block" do
      assert_raises(ArgumentError) { wrapper.wrap { raise(ArgumentError) } }
    end
  end
end
