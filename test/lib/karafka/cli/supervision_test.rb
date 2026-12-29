# frozen_string_literal: true

describe_current do
  let(:runner_class) do
    Class.new do
      include Karafka::Cli::Supervision

      def run(operation_message, &operation)
        supervised(operation_message, &operation)
      end
    end
  end

  let(:runner) { runner_class.new }

  describe "#supervised" do
    it "expect to announce the operation and return its result" do
      result = nil

      assert_output("Operation...\n", "") { result = runner.run("Operation") { :done } }

      assert_equal :done, result
    end

    it "expect to print the failure and raise a validation error with the broker error as cause" do
      error = Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT)
      raised = nil

      assert_output(/Operation .*failed.*Local: Timed out/m) do
        raised = assert_raises(Karafka::Errors::CommandValidationError) do
          runner.run("Operation") { raise error }
        end
      end

      assert_same error, raised.cause
    end

    it "expect not to catch other errors" do
      error = Errno::ENOENT.new

      raised = assert_raises(Errno::ENOENT) do
        runner.run("Operation") { raise error }
      end

      assert_same error, raised
    end
  end
end
