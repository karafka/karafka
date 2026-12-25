# frozen_string_literal: true

describe_current do
  let(:target) { OpenStruct.new }

  describe "std method proxy" do
    it "expect to assign based on the name" do
      value = rand
      method_name = :"method#{rand(100)}"
      target.expects(:"#{method_name}=").with(value)
      described_class.new(target) { public_send(method_name, value) }
    end
  end

  describe "defaults" do
    let(:target) { Struct.new(:max_messages, :max_wait_time).new }
    let(:defaults) do
      lambda do |_|
        max_messages 50
        max_wait_time 500
      end
    end

    it "expect to apply defaults that were not assigned in the block" do
      described_class.new(target, defaults) { max_messages 7 }
      assert_equal 7, target.max_messages
      assert_equal 500, target.max_wait_time
    end

    it "expect to apply all defaults when there is no block" do
      described_class.new(target, defaults)
      assert_equal 50, target.max_messages
      assert_equal 500, target.max_wait_time
    end

    it "expect to apply only the block when defaults are nil" do
      described_class.new(target, nil) { max_messages 7 }
      assert_equal 7, target.max_messages
      assert_nil target.max_wait_time
    end
  end

  describe "pause defaults" do
    let(:target_class) do
      Class.new do
        def pause(**settings)
          @pause ||= {}
          @pause.merge!(settings)
        end
      end
    end

    let(:target) { target_class.new }
    let(:defaults) { ->(_) { pause(timeout: 1, max_timeout: 2) } }

    it "expect not to apply the defaults pause when the block set one" do
      described_class.new(target, defaults) do
        pause(timeout: 5)
        pause(max_timeout: 10)
      end

      assert_equal({ timeout: 5, max_timeout: 10 }, target.pause)
    end

    it "expect to apply the defaults pause when the block only read it" do
      described_class.new(target, defaults) { pause }
      assert_equal({ timeout: 1, max_timeout: 2 }, target.pause)
    end

    it "expect to apply the defaults pause when the block set only nil values" do
      described_class.new(target, defaults) { pause(timeout: nil) }
      assert_equal({ timeout: 1, max_timeout: 2 }, target.pause)
    end

    it "expect not to apply the defaults pause when the block set a false value" do
      described_class.new(target, defaults) { pause(with_exponential_backoff: false) }
      assert_equal({ with_exponential_backoff: false }, target.pause)
    end

    it "expect to apply the defaults pause when there is no block" do
      described_class.new(target, defaults)
      assert_equal({ timeout: 1, max_timeout: 2 }, target.pause)
    end
  end

  describe "ignored method proxy" do
    context "when it is a boolean like named method" do
      it "expect not to pass it further and raise error" do
        method_name = :"method#{rand(100)}?"
        operation = -> { described_class.new(target) { public_send(method_name, 1) } }
        assert_raises(NoMethodError) { operation.call }
      end
    end

    context "when it is a bang method" do
      it "expect not to pass it further and raise error" do
        method_name = :"method#{rand(100)}!"
        operation = -> { described_class.new(target) { public_send(method_name, 1) } }
        assert_raises(NoMethodError) { operation.call }
      end
    end

    context "when it is an assignment method" do
      it "expect not to pass it further and raise error" do
        method_name = :"method#{rand(100)}="
        operation = -> { described_class.new(target) { public_send(method_name, 1) } }
        assert_raises(NoMethodError) { operation.call }
      end
    end
  end
end
