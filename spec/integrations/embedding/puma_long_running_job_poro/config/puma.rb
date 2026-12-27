# frozen_string_literal: true

# Simulates the "ugly" scenario:
# A single Kafka message fans out into a large batch of work (like parsing a 400k-entry parquet
# log drop). The processing outlasts Puma's shutdown window, so when Puma decides to shut down,
# the worker cannot finish in time and Puma master sends SIGKILL.
#
# In this test we simulate a consumer that blocks in processing far longer than the shutdown
# timeout allows, without checking Karafka::App.stopping?. Puma's worker_shutdown_timeout is set
# low so the master will SIGKILL the worker before processing completes.
#
# Expected outcome: Puma master kills the worker with SIGKILL because Embedded.stop blocks
# longer than worker_shutdown_timeout allows.

require "karafka"
require "securerandom"
require "digest"

# Topic prefix follows the suite-wide it-<hash>- convention. The hash is computed from this
# spec's path given as a literal (not from runtime state), so it is environment-independent,
# unique per spec and discoverable via bin/tests_topics_hashes
SPEC_HASH = Digest::MD5.hexdigest(
  "spec/integrations/embedding/puma_long_running_job_poro/flow_spec.rb"
)[0, 6]
TOPIC = "it-#{SPEC_HASH}-#{SecureRandom.hex(6)}".freeze
RESULT_FILE = File.join(__dir__, "..", "result.txt")
SHUTDOWN_FILE = File.join(__dir__, "..", "shutdown.txt")
BOOTED_FILE = File.join(__dir__, "..", "booted.txt")

workers 1
silence_single_worker_warning

preload_app!

# worker_shutdown_timeout controls how long Puma master waits for a worker to exit during
# shutdown before sending SIGKILL. Set it very short to simulate the real-world scenario
# where processing time (200+s) far exceeds the allowed shutdown window.
worker_shutdown_timeout 5

class LongRunningConsumer < Karafka::BaseConsumer
  def consume
    File.write(RESULT_FILE, "consume_started")

    messages.each do |_message|
      # Simulate processing a huge log drop that outlasts the shutdown window, without checking
      # Karafka::App.stopping? — this is the problematic pattern.
      # In reality this would be downloading + parsing a parquet file with 400k entries,
      # deduplicating via Redis, and producing to another topic in batches.
      # The deadline only bounds the wait for the case where the forced kill stops working;
      # the expected run is SIGKILL'd long before it.
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 120
      sleep(0.2) while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
    end

    # Only reached if the worker was never killed; the spec then fails on the shutdown file
    File.write(RESULT_FILE, "consume_finished")
  end
end

Karafka::App.setup do |config|
  config.kafka = { "bootstrap.servers": "127.0.0.1:9092" }
  config.client_id = SecureRandom.hex(6)
  # The killed worker never leaves its group, so with a shared one the next run would wait for its
  # session to time out
  config.group_id = TOPIC
  # Give Karafka plenty of time — but Puma won't wait that long
  config.shutdown_timeout = 120_000
end

Karafka::App.routes.draw do
  topic TOPIC do
    consumer LongRunningConsumer
  end
end

on_worker_boot do
  Karafka::Admin.create_topic(TOPIC, 1, 1)

  # Produce a message that will trigger the long-running consumer
  Karafka.producer.produce_sync(topic: TOPIC, payload: "big-log-drop-s3-event")

  Karafka::Embedded.start
end

# Runs in the master once the worker reported its boot, so after the worker is ready for SIGTERM. The
# consumer can start the job before that, because `on_worker_boot` runs earlier, and a worker that
# gets SIGTERM too early exits without running the shutdown hook
on_booted do
  File.write(BOOTED_FILE, "booted")
end

on_worker_shutdown do
  # This hook calls Embedded.stop which is BLOCKING — it waits until Karafka::App.terminated?
  # Because the consumer is stuck in its processing loop, Karafka can't terminate quickly.
  # Puma master's worker_shutdown_timeout fires and sends SIGKILL to this worker process.
  File.write(SHUTDOWN_FILE, "shutdown_hook_started:#{Time.now.to_f}")
  Karafka::Embedded.stop
  # This line is never reached — worker is SIGKILL'd before Embedded.stop returns
  File.write(SHUTDOWN_FILE, "shutdown_hook_finished:#{Time.now.to_f}")
end
