# frozen_string_literal: true

describe_current do
  let(:proxy) { described_class.new(config) }

  let(:config) { mock("config") }

  describe "#initialize" do
    it "initializes producer_initialization_block as empty lambda" do
      assert_kind_of Proc, proxy.producer_initialization_block
      test_obj = mock("test")
      proxy.producer_initialization_block.call(test_obj)
    end

    it "wraps the config object using SimpleDelegator" do
      assert_kind_of SimpleDelegator, proxy
    end
  end

  describe "#producer" do
    context "when called with a block" do
      it "stores the block" do
        test_block = proc { |_| }
        proxy.producer(&test_block)

        assert_equal test_block, proxy.producer_initialization_block
      end
    end

    context "when called with an instance" do
      it "delegates to config.producer=" do
        producer_instance = stub.responds_like_instance_of(WaterDrop::Producer)
        config.expects(:producer=).with(producer_instance)

        proxy.producer(producer_instance)
      end
    end

    context "when called without arguments or block" do
      it "delegates to config.producer" do
        config.expects(:producer).returns("producer_config")

        result = proxy.producer

        assert_equal "producer_config", result
      end
    end
  end

  describe "delegation" do
    it "delegates method calls to config" do
      config.stubs(:some_method).with("arg1", "arg2").returns("result")

      result = proxy.some_method("arg1", "arg2")

      assert_equal "result", result
    end

    it "delegates methods with blocks to config" do
      config.stubs(:some_method).yields("value")

      yielded_value = nil
      proxy.some_method { |val| yielded_value = val }

      assert_equal "value", yielded_value
    end

    it "responds to methods that config responds to" do
      config.stubs(:respond_to?).with(:some_method, false).returns(true)

      assert_same true, proxy.respond_to?(:some_method)
    end

    it "does not respond to methods that config does not respond to" do
      config.stubs(:respond_to?).with(:unknown_method, false).returns(false)

      assert_same false, proxy.respond_to?(:unknown_method)
    end
  end
end
