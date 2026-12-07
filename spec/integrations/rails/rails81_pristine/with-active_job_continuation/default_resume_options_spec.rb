# frozen_string_literal: true

# In OSS, a Continuation resume with the default `resume_options` (a wait) cannot be scheduled.
# Karafka should report `NotImplementedError` with the `resume_options` hint and not the delayed
# `retry_on` warning

ENV["KARAFKA_CLI"] = "true"

Bundler.require(:default)

require "tempfile"
require "action_controller"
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

strio = StringIO.new

setup_karafka(allow_errors: %w[consumer.consume.error]) do |config|
  config.concurrency = 1
  config.logger = Logger.new(strio)
end

draw_routes do
  active_job_topic DT.topic
end

class ContinuableJob < ActiveJob::Base
  include ActiveJob::Continuable

  queue_as DT.topic

  def perform
    step :prepare do
      DT[:prepared] << true
    end

    step :process do
      raise StandardError, "failed after advancing"
    end
  end
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

ContinuableJob.perform_later

start_karafka_and_wait_until do
  DT[:errors].size >= 2
end

assert_equal [NotImplementedError], DT[:errors].map(&:class).uniq
assert DT[:errors].first.message.include?("self.resume_options = { wait: 0 }")
assert_equal false, strio.string.include?("requires Karafka Pro.")
