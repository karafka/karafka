# Does one consumer group offsets change, so Kafka creates its consumer offsets topic before the
# specs need it.
#
# The `wait_for_kafka` scripts require this file. Run directly, it does a single attempt:
# `bundle exec ruby bin/warm_up_consumer_group_offsets.rb 127.0.0.1:9092`

require "open3"
require "rbconfig"

# Each attempt is a separate process, so a hung librdkafka client ends together with its attempt
# and none of its logs can end up in the output of another one.
#
# @param bootstrap_servers [String]
# @return [Boolean] false when all the attempts failed
def warm_up_consumer_group_offsets(bootstrap_servers)
  attempts = 5

  1.upto(attempts) do |attempt|
    output, status = Open3.capture2e(RbConfig.ruby, __FILE__, bootstrap_servers)

    return true if status.success?

    puts "Consumer group offsets change attempt #{attempt}/#{attempts} failed, its output:"
    puts output
    puts "End of the attempt #{attempt}/#{attempts} output"

    sleep(1)
  end

  puts "Consumer group offsets change did not work in any of #{attempts} attempts!"

  false
end

return unless $PROGRAM_NAME == __FILE__

require "karafka"

# `exit!` does not flush
$stdout.sync = true

Karafka::App.setup do |config|
  config.kafka[:"bootstrap.servers"] = ARGV.fetch(0)
end

Karafka::App.debug!("admin,cgrp,broker,protocol")

# Counted from here and not from the process start, as the boot alone can take 20 seconds on JRuby
timeout = 15
name = "it-warm-up-#{SecureRandom.uuid}"

change = Thread.new do
  Karafka::Admin.create_topic(name, 1, 1)
  Karafka::Admin.seek_consumer_group(name, { name => { 0 => 0 } })
end

# `#join` below raises the same error
change.report_on_exception = false

begin
  finished = change.join(timeout)
ensure
  # librdkafka logs are printed from a background thread that stops together with the process. This
  # thread starts with the first log, so an attempt that failed earlier would wait for it forever.
  Rdkafka::Config.ensure_log_thread
  sleep(0.1) until Rdkafka::Config.log_queue.empty? && Rdkafka::Config.log_queue.num_waiting == 1
end

unless finished
  puts "Hung: no result after #{timeout} seconds"
  # A regular exit closes the client first, which may never end when it hangs
  exit!(1)
end
