# frozen_string_literal: true

describe_current do
  let(:mode_instance) { described_class.new(mode) }

  let(:mode) { :subscribe }

  describe "#initialize" do
    context "when valid mode is provided" do
      %i[subscribe assign].each do |valid_mode|
        context "when mode is #{valid_mode}" do
          let(:mode) { valid_mode }

          it "initializes correctly" do
            mode_instance

            assert_same true, mode_instance.public_send("#{valid_mode}?")
          end
        end
      end
    end

    context "when invalid mode is provided" do
      let(:mode) { :invalid }

      it "raises ArgumentError" do
        error = assert_raises(ArgumentError) { mode_instance }

        assert_equal(
          "Invalid connection mode: invalid. Valid modes: subscribe, assign",
          error.message
        )
      end
    end

    context "when no mode is provided" do
      let(:mode_instance) { described_class.new }

      it "defaults to subscribe" do
        assert_same true, mode_instance.subscribe?
      end
    end
  end

  describe "query methods" do
    %i[subscribe assign].each do |mode_name|
      describe "##{mode_name}?" do
        context "when mode is #{mode_name}" do
          let(:mode) { mode_name }

          it "returns true" do
            assert_same true, mode_instance.public_send("#{mode_name}?")
          end

          it "returns false for other modes" do
            other_modes = %i[subscribe assign] - [mode_name]
            other_modes.each do |other_mode|
              assert_same false, mode_instance.public_send("#{other_mode}?")
            end
          end
        end
      end
    end
  end

  describe "setter methods" do
    %i[subscribe assign].each do |mode_name|
      describe "##{mode_name}!" do
        it "sets mode to #{mode_name}" do
          mode_instance.public_send("#{mode_name}!")

          assert_same true, mode_instance.public_send("#{mode_name}?")
        end

        it "returns the mode symbol" do
          assert_equal mode_name, mode_instance.public_send("#{mode_name}!")
        end
      end
    end
  end

  describe "#to_s" do
    context "when mode is assign" do
      let(:mode) { :assign }

      it "returns string representation" do
        assert_equal "assign", mode_instance.to_s
      end
    end

    context "when mode is subscribe" do
      let(:mode) { :subscribe }

      it "returns string representation" do
        assert_equal "subscribe", mode_instance.to_s
      end
    end
  end

  describe "#to_sym" do
    context "when mode is assign" do
      let(:mode) { :assign }

      it "returns symbol representation" do
        assert_equal :assign, mode_instance.to_sym
      end
    end

    context "when mode is subscribe" do
      let(:mode) { :subscribe }

      it "returns symbol representation" do
        assert_equal :subscribe, mode_instance.to_sym
      end
    end
  end

  describe "state transitions" do
    it "allows multiple state changes" do
      assert_same true, mode_instance.subscribe?

      mode_instance.assign!

      assert_same true, mode_instance.assign?

      mode_instance.subscribe!

      assert_same true, mode_instance.subscribe?
    end
  end
end
