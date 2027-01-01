# frozen_string_literal: true

describe_current do
  let(:config) do
    described_class.new(
      active: active,
      key: key,
      headers: headers,
      parallel: parallel
    )
  end

  let(:active) { true }
  let(:key) { rand }
  let(:payload) { rand }
  let(:headers) { rand }
  let(:parallel) { false }

  describe "#active?" do
    context "when active" do
      let(:active) { true }

      it { assert_same true, config.active? }
    end

    context "when not active" do
      let(:active) { false }

      it { assert_same false, config.active? }
    end
  end

  describe "#parallel?" do
    context "when parallel is false on topic" do
      let(:parallel) { false }

      it { assert_same false, config.parallel? }
    end

    context "when parallel is true on topic but globally disabled" do
      let(:parallel) { true }

      before do
        Karafka::App.config.deserializing.parallel.stubs(:active).returns(false)
      end

      it { assert_same false, config.parallel? }
    end

    context "when parallel is true on topic and globally enabled" do
      let(:parallel) { true }

      before do
        Karafka::App.config.deserializing.parallel.stubs(:active).returns(true)
      end

      it { assert_same true, config.parallel? }
    end

    context "when globally enabled but a custom messages parser is used" do
      let(:parallel) { true }

      before do
        Karafka::App.config.deserializing.parallel.stubs(:active).returns(true)
        Karafka::App.config.internal.messages
          .stubs(:parser)
          .returns(Class.new(Karafka::Messages::Parser).new)
      end

      it { assert_same false, config.parallel? }
    end

    context "when called multiple times" do
      let(:parallel) { true }

      it "caches the result" do
        Karafka::App.config.deserializing.parallel.expects(:active).once.returns(true)

        2.times { assert_same true, config.parallel? }
      end
    end
  end

  describe "#distributor" do
    it "returns the internal default distributor" do
      assert_equal Karafka::App.config.internal.deserializing.distributor, config.distributor
    end

    it "returns an instance of the default Distributor" do
      assert_kind_of Karafka::Deserializing::Parallel::Distributor, config.distributor
    end
  end
end
