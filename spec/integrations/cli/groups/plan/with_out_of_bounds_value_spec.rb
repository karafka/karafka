# frozen_string_literal: true

# karafka groups plan should check value bounds with the broker, name the reason and exit with 1
# when a declared value is out of bounds

setup_karafka

group_id = DT.group

Karafka::App.declaratives.draw do
  consumer_group group_id do
    config "consumer.session.timeout.ms" => 1
  end
end

ARGV[0] = "groups"
ARGV[1] = "plan"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

assert_equal 1, DT[:status]
assert results.include?("configuration is invalid and cannot be applied")
assert results.include?("group.consumer.min.session.timeout.ms")
