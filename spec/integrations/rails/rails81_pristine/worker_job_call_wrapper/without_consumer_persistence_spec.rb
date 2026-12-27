# frozen_string_literal: true

# Karafka should run each consumer job inside the Rails reloader when consumer persistence is
# disabled

# Load all the Railtie stuff like when `rails server`
ENV["KARAFKA_CLI"] = "true"

Bundler.require(:default)

require "action_controller"
require "tempfile"

class ExampleApp < Rails::Application
  config.eager_load = "test"
  # The reloader runs its callbacks only when its reload check passes. Checking on every
  # execution instead of only on file changes makes each wrapped job observable
  config.enable_reloading = true
  config.reload_classes_only_on_change = false
end

dummy_boot_file = "#{Tempfile.new.path}.rb"
# The Railtie picks the wrapper in its `after_initialize` hook. The boot file loads during
# `initialize!` ahead of that hook, the same way `karafka server` boots it, so the persistence
# flag is already set when the Railtie picks the wrapper
File.write(
  dummy_boot_file,
  <<~BOOT
    setup_karafka do |config|
      config.consumer_persistence = false
      config.max_messages = 1
      # One worker thread: with several, jobs spread across threads, so a per-thread
      # token does not prove each job got its own wrapper execution
      config.concurrency = 1
    end
  BOOT
)
ENV["KARAFKA_BOOT_FILE"] = dummy_boot_file

ExampleApp.initialize!

Rails.application.reloader.to_run do
  Thread.current[:wrapper_run_id] = SecureRandom.uuid
end

Rails.application.reloader.to_complete do
  DT[:completed] << Thread.current[:wrapper_run_id]
  Thread.current[:wrapper_run_id] = nil
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:runs] << Thread.current[:wrapper_run_id]
  end
end

draw_routes(Consumer)
produce_many(DT.topic, DT.uuids(5))

start_karafka_and_wait_until do
  DT[:runs].size >= 5
end

assert_equal(
  Rails.application.reloader,
  Karafka::App.config.internal.processing.worker_job_call_wrapper
)
assert_equal 5, DT[:runs].size
assert DT[:runs].none?(&:nil?)
assert_equal 5, DT[:runs].uniq.size
assert (DT[:runs] - DT[:completed]).empty?
