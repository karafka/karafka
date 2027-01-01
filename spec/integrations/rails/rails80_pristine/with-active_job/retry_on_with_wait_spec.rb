# frozen_string_literal: true

# Karafka should raise `ProFeatureRequiredError` naming the job's own error when a Rails 8.0
# `retry_on` with the default wait retries a job in OSS. Rails 8.0 has no ActiveJob Continuation

ENV["KARAFKA_CLI"] = "true"

Bundler.require(:default)

require "action_controller"
require "tempfile"
require "active_job"
require "active_job/karafka"

ActiveJob::Base.extend Karafka::ActiveJob::JobExtensions
ActiveJob::Base.queue_adapter = :karafka

class ExampleApp < Rails::Application
  config.eager_load = "test"
end

dummy_boot_file = "#{Tempfile.new.path}.rb"
FileUtils.touch(dummy_boot_file)
ENV["KARAFKA_BOOT_FILE"] = dummy_boot_file

ExampleApp.initialize!

setup_karafka(allow_errors: %w[consumer.consume.error])

draw_routes do
  active_job_topic DT.topic
end

DeadlockError = Class.new(StandardError)

class DeadlockedJob < ActiveJob::Base
  queue_as DT.topic

  retry_on DeadlockError

  def perform
    raise DeadlockError
  end
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

DeadlockedJob.perform_later

start_karafka_and_wait_until do
  DT[:errors].size >= 2
end

assert Rails.version.starts_with?("8.0.")
assert_equal false, ActiveJob.const_defined?(:Continuable)
assert_equal [Karafka::Errors::ProFeatureRequiredError], DT[:errors].map(&:class).uniq
assert DT[:errors].first.message.include?("after: DeadlockError")
assert_equal [DeadlockError], DT[:errors].map { |error| error.cause.class }.uniq
