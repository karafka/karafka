# frozen_string_literal: true

describe_current do
  let(:printed) { [] }

  let(:command) do
    supervision = described_class

    Class.new do
      include supervision

      def call(&block)
        supervised("Doing things", &block)
      end
    end.new
  end

  before do
    lines = printed
    command.stubs(:puts).with { |text| lines << text.to_s }
  end

  describe "#supervised" do
    it "announces the operation and returns its result" do
      assert_equal 7, command.call { 7 }
      assert_equal ["Doing things..."], printed
    end

    context "when the operation fails with an rdkafka error" do
      let(:error) { Rdkafka::RdkafkaError.new(30) }

      it "prints the failure with the error and raises the mapped error" do
        raised = assert_raises(Karafka::Errors::CommandValidationError) do
          command.call { raise error }
        end

        assert_same error, raised.cause
        assert_equal 3, printed.size
        assert_includes printed[1], "Doing things"
        assert_includes printed[1], "failed"
        assert_includes printed[2], "group_authorization_failed"
      end
    end

    context "when the operation fails with another error" do
      it "does not handle it" do
        assert_raises(ZeroDivisionError) { command.call { 1 / 0 } }
      end
    end
  end
end
