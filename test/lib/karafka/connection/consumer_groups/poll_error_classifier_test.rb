# frozen_string_literal: true

describe_current do
  let(:decision) { classifier.call(error, app_running: app_running) }

  let(:classifier) { described_class.new(auto_create_topics: auto_create_topics) }
  let(:error) { Rdkafka::RdkafkaError.new(response, fatal: fatal, details: details) }
  let(:fatal) { false }
  let(:details) { {} }
  let(:auto_create_topics) { false }
  let(:app_running) { true }

  fatal_code = Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL
  timed_out_code = Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT

  # response code, fatal, details, auto_create_topics, app_running => action, report
  {
    "end of partition" => [-191, false, {}, false, true, :return_details, false],
    "end of partition even when fatal" => [-191, true, {}, false, true, :return_details, false],
    "unknown topic with auto create" => [3, false, {}, true, true, :topics_unknown, false],
    "unknown topic with auto create when stopping" => [3, false, {}, true, false, :topics_unknown, false],
    "unknown topic without auto create" => [3, false, {}, false, true, :retry, true],
    "unknown topic without auto create when stopping" => [3, false, {}, false, false, :raise, true],
    "fatal unknown topic without auto create" => [3, true, {}, false, true, :raise, true],
    "max poll exceeded" => [-147, false, {}, false, true, :retry, true],
    "network exception" => [13, false, {}, false, true, :retry, true],
    "transport" => [-195, false, {}, false, true, :retry, true],
    "non fatal unreleased instance id" => [111, false, {}, false, true, :retry, true],
    "fatal unreleased instance id" => [111, true, {}, false, true, :raise, true],
    "fatal fenced instance id" => [82, true, {}, false, true, :raise, true],
    "fatal error" => [fatal_code, true, {}, false, true, :raise, true],
    "non fatal fatal code" => [fatal_code, false, {}, false, true, :retry, false],
    "partition error" => [timed_out_code, false, { offset: 10 }, false, true, :retry, true],
    "other error" => [timed_out_code, false, {}, false, true, :retry, false],
    "other error when stopping" => [timed_out_code, false, {}, false, false, :retry, false]
  }.each do |name, (code, is_fatal, error_details, auto_create, running, action, report)|
    context "when #{name}" do
      let(:response) { code }
      let(:fatal) { is_fatal }
      let(:details) { error_details }
      let(:auto_create_topics) { auto_create }
      let(:app_running) { running }

      it { assert_equal action, decision.action }
      it { assert_equal report, decision.report }
    end
  end
end
