# frozen_string_literal: true

RSpec.describe_current do
  subject(:decision) do
    classifier.call(error, auto_create_topics: auto_create_topics, app_running: app_running)
  end

  let(:classifier) { described_class.new }
  let(:error) { Rdkafka::RdkafkaError.new(response, fatal: fatal, details: details) }
  let(:fatal) { false }
  let(:details) { {} }
  let(:auto_create_topics) { false }
  let(:app_running) { true }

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
    "fatal error" => [-150, true, {}, false, true, :raise, true],
    "non fatal fatal code" => [-150, false, {}, false, true, :retry, false],
    "partition error" => [-185, false, { offset: 10 }, false, true, :retry, true],
    "other error" => [-185, false, {}, false, true, :retry, false],
    "other error when stopping" => [-185, false, {}, false, false, :retry, false]
  }.each do |name, (code, is_fatal, error_details, auto_create, running, action, report)|
    context "when #{name}" do
      let(:response) { code }
      let(:fatal) { is_fatal }
      let(:details) { error_details }
      let(:auto_create_topics) { auto_create }
      let(:app_running) { running }

      it { expect(decision.action).to eq(action) }
      it { expect(decision.report).to eq(report) }
    end
  end
end
