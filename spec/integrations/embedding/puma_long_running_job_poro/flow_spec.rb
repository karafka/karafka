# frozen_string_literal: true

# This test demonstrates the "ugly" scenario: a long-running Karafka consumer embedded in Puma
# blocks the worker shutdown. Because processing never finishes within Puma's
# worker_shutdown_timeout, Puma master sends SIGKILL to the worker.
#
# The key issue: Karafka::Embedded.stop is blocking (it waits for App.terminated?), but the
# consumer's #consume method is stuck in a long loop without checking Karafka::App.stopping?.
# Puma master cannot wait forever and kills the worker.
#
# When processing a single Kafka message that represents a large parquet log drop (400k entries)
# takes far longer than Puma's allowed shutdown window, the worker is always killed.
#
# The spec drives the shutdown: it spawns Puma, waits until the worker is booted and the job
# started, sends SIGTERM and waits for the master to exit. Every wait ends on a state signal or a monotonic deadline, and a
# missed deadline or a failed check prints the state it saw before exiting 1. The remaining
# wall-clock assumption is inherent to the scenario: the worker must reach its shutdown hook
# within Puma's worker_shutdown_timeout.

Bundler.require(:default)

shutdown_file = File.join(__dir__, "shutdown.txt")
result_file = File.join(__dir__, "result.txt")
booted_file = File.join(__dir__, "booted.txt")
files = [shutdown_file, result_file, booted_file]
files.each { |f| File.delete(f) if File.exist?(f) }

monotonic = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

pid = Process.spawn("bundle exec ruby config/app.rb -s puma")

status = nil
deadline = monotonic.call + 120

# The worker has to be booted as well, as before that SIGTERM ends it without the shutdown hook
ready = -> { File.exist?(result_file) && File.exist?(booted_file) }

until ready.call || status || monotonic.call > deadline
  status = Process.wait2(pid, Process::WNOHANG)&.last
  sleep(0.1)
end

if status
  warn "Puma master exited (#{status.to_i}) before the consumer started the long job"
  exit 1
end

unless ready.call
  begin
    Process.kill("KILL", pid)
  rescue Errno::ESRCH
    nil
  end

  begin
    Process.wait(pid)
  rescue Errno::ECHILD
    nil
  end

  warn "not ready in time: job started=#{File.exist?(result_file)} " \
       "worker booted=#{File.exist?(booted_file)}"
  exit 1
end

Process.kill("TERM", pid)

status = nil
deadline = monotonic.call + 30

until status || monotonic.call > deadline
  status = Process.wait2(pid, Process::WNOHANG)&.last
  sleep(0.1)
end

unless status
  begin
    Process.kill("KILL", pid)
  rescue Errno::ESRCH
    nil
  end

  begin
    Process.wait(pid)
  rescue Errno::ECHILD
    nil
  end

  warn "Puma master did not exit within 30 seconds of SIGTERM"
  exit 1
end

# Read the shutdown file to verify the worker was SIGKILL'd during shutdown
shutdown_result = File.exist?(shutdown_file) ? File.read(shutdown_file) : "no_shutdown_file"
result = File.exist?(result_file) ? File.read(result_file) : "no_result"

# Clean up
files.each { |f| File.delete(f) if File.exist?(f) }

# Verify:
# 1. Puma master exited via SIGTERM (15) — our test trigger
# 2. The shutdown hook started but never finished — proving the worker was SIGKILL'd while
#    Embedded.stop waited on the unfinished job
unless status.to_i == 15
  warn "Puma master exited with #{status.to_i}, expected SIGTERM (15)"
  exit 1
end

unless shutdown_result.start_with?("shutdown_hook_started:") &&
    !shutdown_result.include?("shutdown_hook_finished")
  warn "worker was not killed inside Embedded.stop: shutdown=#{shutdown_result.inspect} " \
       "job=#{result.inspect}"
  exit 1
end

exit 0
