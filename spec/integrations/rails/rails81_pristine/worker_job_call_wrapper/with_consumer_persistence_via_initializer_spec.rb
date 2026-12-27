# frozen_string_literal: true

# Karafka should run each consumer job inside the Rails executor when consumer persistence is
# enabled and the Karafka setup runs in an `after_initialize` block of an initializer

# Load all the Railtie stuff like when `rails server`
ENV["KARAFKA_CLI"] = "true"

Bundler.require(:default)

require "action_controller"

# The Railtie registers its `after_initialize` hook before this initializer loads, so the hook
# runs before the `after_initialize` block below and the persistence flag set there is applied
# only after it
initializer_dir = Dir.mktmpdir
FileUtils.mkdir_p(File.join(initializer_dir, "config", "initializers"))
File.write(
  File.join(initializer_dir, "config", "initializers", "karafka.rb"),
  <<~INITIALIZER
    Rails.configuration.after_initialize do
      setup_karafka do |config|
        config.consumer_persistence = true
        config.max_messages = 1
        # One worker thread: with several, jobs spread across threads, so a per-thread
        # token does not prove each job got its own wrapper execution
        config.concurrency = 1
      end
    end
  INITIALIZER
)

class ExampleApp < Rails::Application
  config.eager_load = "test"
  # The reloader also runs the executor, so only the absence of class unloads below tells the
  # executor flow apart from the reloader one. Reloading has to stay enabled for that
  config.enable_reloading = true
  config.reload_classes_only_on_change = false
end

ExampleApp.config.root = initializer_dir
ENV["KARAFKA_BOOT_FILE"] = "false"

ExampleApp.initialize!

Rails.application.executor.to_run do
  Thread.current[:wrapper_run_id] = SecureRandom.uuid
end

Rails.application.executor.to_complete do
  DT[:completed] << Thread.current[:wrapper_run_id]
  Thread.current[:wrapper_run_id] = nil
end

Rails.application.reloader.after_class_unload { DT[:unloads] << true }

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

assert_equal 5, DT[:runs].size
assert DT[:runs].none?(&:nil?)
assert_equal 5, DT[:runs].uniq.size
assert (DT[:runs] - DT[:completed]).empty?
assert DT[:unloads].empty?
