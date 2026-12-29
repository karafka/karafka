# frozen_string_literal: true

describe_current do
  let(:execution_mode) { described_class.new(mode) }

  let(:mode) { :standalone }

  describe "#initialize" do
    context "when valid mode is provided" do
      %i[standalone embedded supervisor swarm].each do |valid_mode|
        context "when mode is #{valid_mode}" do
          let(:mode) { valid_mode }

          it "initializes correctly" do
            assert_same true, execution_mode.public_send("#{valid_mode}?")
          end
        end
      end
    end

    context "when invalid mode is provided" do
      let(:mode) { :invalid }

      it "raises UnsupportedCaseError" do
        error = assert_raises(Karafka::Errors::UnsupportedCaseError) { execution_mode }

        assert_equal "invalid", error.message
      end
    end

    context "when no mode is provided" do
      let(:execution_mode) { described_class.new }

      it "defaults to standalone" do
        assert_same true, execution_mode.standalone?
      end
    end
  end

  describe "query methods" do
    %i[standalone embedded supervisor swarm].each do |mode_name|
      describe "##{mode_name}?" do
        context "when mode is #{mode_name}" do
          let(:mode) { mode_name }

          it "returns true" do
            assert_same true, execution_mode.public_send("#{mode_name}?")
          end

          it "returns false for other modes" do
            other_modes = %i[standalone embedded supervisor swarm] - [mode_name]
            other_modes.each do |other_mode|
              assert_same false, execution_mode.public_send("#{other_mode}?")
            end
          end
        end
      end
    end
  end

  describe "setter methods" do
    %i[standalone embedded supervisor swarm].each do |mode_name|
      describe "##{mode_name}!" do
        it "sets mode to #{mode_name}" do
          execution_mode.public_send("#{mode_name}!")
          assert_same true, execution_mode.public_send("#{mode_name}?")
        end

        it "returns the mode symbol" do
          assert_equal mode_name, execution_mode.public_send("#{mode_name}!")
        end
      end
    end
  end

  describe "#to_s" do
    context "when mode is embedded" do
      let(:mode) { :embedded }

      it "returns string representation" do
        assert_equal "embedded", execution_mode.to_s
      end
    end

    context "when mode is swarm" do
      let(:mode) { :swarm }

      it "returns string representation" do
        assert_equal "swarm", execution_mode.to_s
      end
    end
  end

  describe "#to_sym" do
    context "when mode is embedded" do
      let(:mode) { :embedded }

      it "returns symbol representation" do
        assert_equal :embedded, execution_mode.to_sym
      end
    end

    context "when mode is supervisor" do
      let(:mode) { :supervisor }

      it "returns symbol representation" do
        assert_equal :supervisor, execution_mode.to_sym
      end
    end
  end

  describe "state transitions" do
    it "allows multiple state changes" do
      assert_same true, execution_mode.standalone?

      execution_mode.embedded!
      assert_same true, execution_mode.embedded?

      execution_mode.swarm!
      assert_same true, execution_mode.swarm?

      execution_mode.supervisor!
      assert_same true, execution_mode.supervisor?

      execution_mode.standalone!
      assert_same true, execution_mode.standalone?
    end
  end

  describe "#==" do
    context "when comparing with symbols" do
      it "returns true when mode matches" do
        assert_same(true, execution_mode == :standalone)
      end

      it "returns false when mode does not match" do
        assert_same(false, execution_mode == :embedded)
      end
    end

    context "when comparing with strings" do
      it "returns true when mode matches" do
        assert_same(true, execution_mode == "standalone")
      end

      it "returns false when mode does not match" do
        assert_same(false, execution_mode == "embedded")
      end
    end

    context "when comparing with another ExecutionMode" do
      let(:other_mode) { described_class.new(:standalone) }

      it "returns true when modes match" do
        assert_same(true, execution_mode == other_mode)
      end

      it "returns false when modes do not match" do
        other_mode.embedded!
        assert_same(false, execution_mode == other_mode)
      end
    end

    context "when comparing with other types" do
      it "returns false for nil" do
        assert_same false, execution_mode.nil?
      end

      it "returns false for numbers" do
        assert_same(false, execution_mode == 123)
      end

      it "returns false for arrays" do
        assert_same(false, execution_mode == [:standalone])
      end
    end

    context "when mode is changed" do
      it "comparison reflects the new mode" do
        assert_same(true, execution_mode == :standalone)
        assert_same(true, execution_mode == "standalone")

        execution_mode.swarm!

        assert_same(true, execution_mode == :swarm)
        assert_same(true, execution_mode == "swarm")
        assert_same(false, execution_mode == :standalone)
        assert_same(false, execution_mode == "standalone")
      end
    end
  end
end
