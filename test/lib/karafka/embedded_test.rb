# frozen_string_literal: true

describe_current do
  let(:embedded) { described_class }

  # Embedded calls the server from its own threads
  let(:calls) { Queue.new }

  describe "#start" do
    let(:original_execution_mode) { Karafka::Server.execution_mode.to_sym }

    # The fact that it runs in a separate thread (non-blocking) is checked in the integrations
    before do
      original_execution_mode
      Karafka::Server.stubs(:start).with { |*args| calls << args }
    end

    after do
      Karafka::Server.execution_mode.public_send(:"#{original_execution_mode}!")
      Karafka::Process.tags.delete(:execution_mode)
    end

    it "expect to invoke server start" do
      embedded.start.join(5)

      assert_equal 1, calls.size
    end
  end

  describe "#stop" do
    before do
      # Read before the threads start: `let` is not thread safe in Minitest
      calls
      Karafka::Server.stubs(:stop).with { |*args| calls << args }
      Karafka::App.stubs(:terminated?).returns(true)
    end

    it "expect to invoke server stop" do
      embedded.stop

      assert_equal [], calls.pop(timeout: 5)
      assert_nil calls.pop(timeout: 0.1)
    end
  end

  describe "#quiet" do
    before { Karafka::Server.stubs(:quiet).with { |*args| calls << args } }

    it "expect to invoke server quiet" do
      embedded.quiet

      assert_equal 1, calls.size
    end
  end
end
