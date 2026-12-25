# frozen_string_literal: true

# This helper content is being used only in the forked integration tests processes.

unless ENV.key?("PRISTINE_MODE")
  require "warning"

  if Warning.respond_to?(:categories)
    (Warning.categories - %i[experimental]).each do |cat|
      Warning[cat] = true
    end
  end
  $VERBOSE = true

  Warning.process do |warning|
    next unless warning.include?(Dir.pwd)
    # Filter out warnings we don't care about in specs
    next if warning.include?("_spec")
    # We redefine whole bunch of stuff to simulate various scenarios
    next if warning.include?("previous definition of")
    next if warning.include?("method redefined")
    next if warning.include?("vendor/")
    # Multi-delegator redefining is expected
    next if warning.include?("multi_delegator.rb")
    # We redefine it on purpose
    next if warning.include?("fixture_file")

    raise "Warning in your code: #{warning}"
  end
end

ENV["KARAFKA_ENV"] = "test"

unless ENV["PRISTINE_MODE"]
  require "bundler"
  Bundler.setup(:default, :test, :integrations)
  require_relative "../lib/karafka"
end

require "digest"
require "monitor"
require "singleton"
require "securerandom"
require "stringio"
require "tempfile"
require "timeout"
require "tmpdir"
require_relative "support/data_collector"
require_relative "support/duplications_detector"

Thread.abort_on_exception = true

# Make sure all logs are always flushed
$stdout.sync = true

# Alias data collector for shorter referencing
DT = DataCollector

# Test setup for the framework
# @param allow_errors [true, false, Array<String>] Should we allow any errors (true), none (false)
#   or a given types (array with types)
# @param pro [Boolean] is it a pro spec
# @param log_messages [Boolean] should we log payloads in WaterDrop for the default producer
# @param duplications_detection [Boolean] should we fail on repeated offsets or topic/partition
#   mix-ups in fetched data
# @param consumer_group_protocol [Boolean] use KIP-848 consumer group protocol
def setup_karafka(
  allow_errors: false,
  # automatically load pro for all the pro specs unless stated otherwise
  pro: caller_locations(1..1).first.path.include?("integrations/pro/"),
  log_messages: true,
  duplications_detection: true,
  consumer_group_protocol: false
)
  # Auto-skip multi-broker tests when running on single-broker setup
  # Tests/directories with "multi_broker" in the name require multiple brokers
  # Pattern: *_multi_broker_sequential* for tests requiring 2+ brokers to run sequentially
  caller_path = caller_locations(1..1).first.path
  if caller_path.include?("multi_broker")
    # Check broker count from environment variable to avoid double Karafka setup
    bootstrap_servers = ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092")
    broker_count = bootstrap_servers.split(",").size
    # Extract required broker count from path (e.g., multi_broker_3 requires 3 brokers)
    # Defaults to 2 if no number specified
    required_brokers = caller_path[/multi_broker_(\d+)/, 1]&.to_i || 2
    exit 0 unless broker_count >= required_brokers
  end

  # If the spec  is in pro, run in pro mode
  become_pro! if pro

  Karafka::App.setup do |config|
    config.kafka = {
      "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
      "statistics.interval.ms": 100,
      # We need to send this often as in specs we do time sensitive things and we may be kicked
      # out of the consumer group if it is not delivered fast enough
      "heartbeat.interval.ms": 1_000,
      "queue.buffering.max.ms": 5,
      "partition.assignment.strategy": "range,roundrobin",
      # Broker auto-create can start two CreateTopics for one topic and log TOPIC_ALREADY_EXISTS.
      # Specs create their topics upfront. Specs that test auto-create turn it back on.
      "allow.auto.create.topics": false
    }
    config.client_id = DT.group
    # Prevents conflicts when running in parallel
    config.group_id = DT.group
    config.pause.timeout = 1
    config.pause.max_timeout = 1
    config.pause.with_exponential_backoff = false
    config.max_wait_time = 200
    config.shutdown_timeout = 30_000
    config.swarm.nodes = 2
    config.internal.connection.reset_backoff = 1_000
    # Admin sleeps this long after each async operation (e.g. topic creation) before checking if
    # its result is visible. Topic creation runs under a cross-process lock, so the default 500ms
    # is paid by each spec and also serializes all concurrently booting specs
    config.admin.retry_backoff = 100

    # Allows to overwrite any option we're interested in
    yield(config) if block_given?

    # Apply KIP-848 consumer group protocol configuration if requested
    if consumer_group_protocol
      config.kafka[:"group.protocol"] = "consumer"
      config.kafka.delete(:"partition.assignment.strategy")
      config.kafka.delete(:"heartbeat.interval.ms")
    end

    # Configure producer once everything else has been configured
    config.producer = WaterDrop::Producer.new do |producer_config|
      producer_config.kafka = Karafka::Setup::AttributesMap.producer(config.kafka.dup)
      producer_config.logger = config.logger
      # We need to wait a lot sometimes because we create a lot of new topics and this can take
      # time
      producer_config.max_wait_timeout = 120_000 # 2 minutes
      # We set this randomly as a way of covering both cases in the integrations before we fully
      # retire the thread backend
      producer_config.polling.mode = %i[thread fd].sample
    end

    # This will ensure, that the recurring tasks data does not leak in between tests (if needed)
    if Karafka.pro?
      # Do not redefine topics locations if re-configured
      unless @setup_karafka_first_run
        config.recurring_tasks.group_id = DT.uuid
        config.recurring_tasks.topics.schedules.name = DT.uuid
        config.recurring_tasks.topics.logs.name = DT.uuid
        # Run often so we do not wait on the first run
        config.recurring_tasks.interval = 1_000

        config.scheduled_messages.interval = 1_000
      end

      config.recurring_tasks.producer = Karafka.producer
    end
  end

  Karafka.logger.level = "debug"

  unless @setup_karafka_first_run
    # We turn on all the instrumentation just to make sure it works also in the integration specs
    Karafka.monitor.subscribe(Karafka::Instrumentation::LoggerListener.new)
    Karafka.monitor.subscribe(Karafka::Instrumentation::ProctitleListener.new)
  end

  # We turn on also WaterDrop instrumentation the same way and for the same reasons as above
  listener = WaterDrop::Instrumentation::LoggerListener.new(
    Karafka.logger,
    log_messages: log_messages
  )

  Karafka.producer.monitor.subscribe(listener)

  # Ensure there are no duplicates in the fetched data
  Karafka::App.monitor.subscribe(DuplicationsDetector.new(self)) if duplications_detection

  return if allow_errors == true

  # For integration specs where we do not expect any errors, we can set this and it will
  # immediately exit when any error occurs in the flow
  # There are some specs where we want to allow only a particular type of error, then we can set
  # it explicitly
  Karafka::App.monitor.subscribe("error.occurred") do |event|
    # This allows us to specify errors we expect while not ignoring others
    next if allow_errors.is_a?(Array) && allow_errors.include?(event[:type])

    # Print error event details in case we are going to exit
    Karafka.logger.fatal event[:error]

    # This sleep buys us some time before exit so logs are flushed
    sleep(0.5)

    exit! 8
  end
ensure
  @setup_karafka_first_run = true
end

# Loads the web UI for integration specs of tracking
# @param migrate [Boolean] should we migrate and create topics. Defaults to true
def setup_web(migrate: true)
  require "karafka/web"

  # Use new groups and topics for each spec, so we don't end up with conflicts
  Karafka::Web.setup do |config|
    config.group_id = DT.uuid
    config.topics.consumers.reports.name = DT.uuid
    config.topics.consumers.states.name = DT.uuid
    config.topics.consumers.metrics.name = DT.uuid
    config.topics.consumers.commands.name = DT.uuid
    config.topics.errors.name = DT.uuid

    yield(config) if block_given?
  end

  Karafka::Web.enable!

  return unless migrate

  # On freshly created topics (single-broker KRaft) the initial state we just produced may not
  # yet be visible to the fresh admin consumer the migrator uses to read it back, so `current!`
  # can transiently raise a `MissingConsumers*Error`. In the Web processing consumer this
  # self-heals because `current!` runs in a poll loop, but here `migrate` runs once, so we retry
  # it until the watermark settles. All migration steps are idempotent, so re-running is safe.
  attempts = 0

  begin
    Karafka::Web::Installer.new.migrate
  rescue Karafka::Web::Errors::BaseError
    attempts += 1

    raise if attempts > 5

    sleep(1)
    retry
  end
end

# Configures the testing framework in a given spec and allows to run it inline (in the same file)
#
# @param framework [Symbol] framework we want to configure
def setup_testing(framework)
  if framework == :rspec
    require "rspec"
    require "rspec/autorun"
    require "karafka/testing"
    require "karafka/testing/rspec/helpers"

    RSpec.configure do |config|
      config.include Karafka::Testing::RSpec::Helpers

      config.disable_monkey_patching!
      config.order = :random

      config.expect_with :rspec do |expectations|
        expectations.include_chain_clauses_in_custom_matcher_descriptions = true
      end

      config.after do
        clear_app_draws
        Karafka.monitor.notifications_bus.clear
        Karafka::App.config.internal.routing.activity_manager.clear
        Karafka::Processing::ConsumerGroups::InlineInsights::Tracker.clear
      end
    end
  else
    raise
  end
end

# Switches specs into a Pro mode
def become_pro!
  # Do not become pro if already pro
  return if Karafka.pro?

  mod = Module.new do
    class << self
      def token
        ENV.fetch("KARAFKA_PRO_LICENSE_TOKEN")
      end

      def version
        "1.0.0"
      end
    end
  end

  Karafka.const_set(:License, mod) unless Karafka.const_defined?(:License)
  require "karafka/pro/loader"
  Karafka::Pro::Loader.require_all
  require_relative "support/flow_stabilizer"
end

# Configures ActiveJob stuff in a similar way as the Railtie does for full Rails setup
def setup_active_job
  require "active_job"
  require "active_job/karafka"

  # This is done in Railtie but here we use only ActiveJob, not Rails
  ActiveJob::Base.extend Karafka::ActiveJob::JobExtensions
  ActiveJob::Base.queue_adapter = :karafka
end

# Sets up a raw rdkafka consumer
# @param options [Hash] rdkafka consumer options if we need to overwrite defaults
def setup_rdkafka_consumer(options = {})
  config = {
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "group.id": Karafka::App.routes.first.id,
    "auto.offset.reset": "earliest",
    "enable.auto.offset.store": "false",
    "partition.assignment.strategy": "range,roundrobin"
  }.merge!(options)

  Rdkafka::Config.new(
    Karafka::Setup::AttributesMap.consumer(config)
  ).consumer
end

# Clears all routing and declaratives state
def clear_app_draws
  Karafka::App.routes.clear
  Karafka::App.declaratives.repository.clear
end

# Declares topic structure (partitions / replication_factor / config) independently from
# routing, mirroring `Karafka::App.declaratives.draw`. This is the preferred way to declare
# partition counts and Kafka-level config in specs; keep `draw_routes` for pure routing and
# consumer wiring.
#
# @param create_topics [Boolean] should we create the declared topics (true by default)
# @param block [Proc] block with topic declarations
#
# @note Call `draw_topics` BEFORE `draw_routes` when both reference the same topic, so the
#   `draw_topics` config wins under the repository's first-declaration-wins semantics.
#
# @example
#   draw_topics do
#     topic DT.topic do
#       partitions 2
#     end
#   end
def draw_topics(create_topics: true, &block)
  Karafka::App.declaratives.draw(&block)

  return unless create_topics

  create_declarative_topics
end

# Sets up default routes (mostly used in integration specs) or allows to configure custom routes
# by providing a block
# @param consumer_class [Class, nil] consumer class we want to use if going with defaults
# @param create_topics [Boolean] should we create the defined topics (true by default)
# @param block [Proc] block with routes we want to draw if going with complex routes setup
def draw_routes(consumer_class = nil, create_topics: true, &block)
  Karafka::App.routes.draw do
    if block
      instance_eval(&block)
    else
      consumer_group DT.group do
        topic DT.topic do
          consumer consumer_class
        end
      end
    end
  end

  return unless create_topics

  # Ensure every routed topic has a declaration so it gets created. Already-declared topics
  # (via `draw_topics` or an inline `config()`) are returned unchanged (first-declaration-wins);
  # plain routed topics get the default 1-partition / RF-1 declaration, preserving the previous
  # behaviour where iterating the routing tree auto-created these declarations.
  fetch_routes_topics.each(&:declaratives)

  create_declarative_topics
end

# Returns the librdkafka position of a topic partition, so the offset of the next message it
# would fetch
# @param client [Karafka::Connection::ConsumerGroups::Client] client of the consumer
# @param topic_name [String]
# @param partition [Integer]
# @return [Integer] position or -1 when there is none yet
def fetch_position(client, topic_name, partition)
  tpl = Rdkafka::Consumer::TopicPartitionList.new(
    topic_name => [Rdkafka::Consumer::Partition.new(partition, nil, 0)]
  )

  client.wrapped_kafka.position(tpl).to_h.fetch(topic_name).first.offset || -1
end

# Records the number of items of every `Rdkafka::Consumer#poll_batch_nb` call in `DT[:drains]`,
# so a drain spec can assert that the drain ran (or, with batch polling off, that it never did)
def track_drains
  Rdkafka::Consumer.prepend(
    Module.new do
      def poll_batch_nb(...)
        items = super
        DT[:drains] << items.size
        items
      end
    end
  )
end

# Records the seeks the drain planned, as `[partition, offset]`, in `DT[:drain_rewinds]` and
# `DT[:drain_alignments]`
def track_drain_seek_plans
  Karafka::Connection::ConsumerGroups::Client.prepend(
    Module.new do
      private

      def seek_after_drain(rewinds, alignments)
        rewinds&.each { |seek| DT[:drain_rewinds] << [seek.partition, seek.offset] }
        alignments&.each { |seek| DT[:drain_alignments] << [seek.partition, seek.offset] }

        super
      end
    end
  )
end

# Returns the next offset that we would consume if we would subscribe again
# @param topic [String] topic we are interested in
# @param normalize [Boolean]
# @param group_id [String]
# @return [Integer] next offset we would consume
#
# @note Please note, that for `latest` seek offset, -1 means from high-watermark. We simplify it
#   in our specs but it is worth keeping in mind.
def fetch_next_offset(
  topic = DT.topic,
  normalize: true,
  group_id: Karafka::App.routes.first.id
)
  results = Karafka::Admin.read_lags_with_offsets
  part_results = results.fetch(group_id).fetch(topic)[0]
  offset = part_results.fetch(:offset)

  return offset unless normalize

  offset.negative? ? 0 : offset
end

# @return [Array<Karafka::Routing::Topic>] all topics (declaratives and non-declaratives)
def fetch_routes_topics
  Karafka::App.routes.map { |route| route.topics.to_a }.flatten
end

# @return [Array<Karafka::Declaratives::Topic>] active declarations in the shared repository.
#   Populated by `draw_topics` (DSL) and by the routing `config()` bridge alike.
def fetch_declarative_topics
  Karafka::App.declaratives.repository.active
end

# @return [Hash] hash with names of topics and configs as values or false for topics for which
#   we should use the defaults. Topic configs come from the declaratives repository (the single
#   source of truth); implicit DLQ `it-*` topics are additionally discovered from routing since
#   they are not declared anywhere.
def fetch_declarative_topics_configs
  accu = {}

  fetch_declarative_topics.each do |declaration|
    accu[declaration.name] ||= declaration
  end

  fetch_routes_topics.each do |topic|
    next unless topic.dead_letter_queue?
    next unless topic.dead_letter_queue.topic

    dlq_topic = topic.dead_letter_queue.topic.to_s

    # Only pre-create DLQ topics that follow the integration test naming convention.
    # Some specs use hardcoded names like "dead_messages" or symbols like :strategy
    # that are not real auto-created topics.
    next unless dlq_topic.start_with?("it-")

    accu[dlq_topic] ||= false
  end

  accu
end

# Creates all declared topics (via `draw_topics` and/or the routing `config()` bridge) so they
# are available for the specs.
# If a topic is already created for example with more partitions, this will do nothing.
#
# @note This code ensures that we do not create multiple topics from multiple tests at the same
#   time because under heavy creation load, Kafka hangs sometimes. Keep in mind, this lowers number
#   of topics created concurrently but some particular specs create topics on their own. The
#   quantity however should be small enough for Kafka to handle.
def create_declarative_topics
  lock = File.open(File.join(Dir.tmpdir, "create_routes_topics.lock"), File::CREAT | File::RDWR)
  lock.flock(File::LOCK_EX)

  # Create 3 topics in parallel to make specs bootstrapping faster
  fetch_declarative_topics_configs.each_slice(3).to_a.each do |slice|
    slice.map do |name, config|
      args = if config
        [config.partitions, config.replication_factor, config.details]
      else
        [1, 1, {}]
      end

      # All integration tests topics names always have to start with it-
      unless name.start_with?("it-")

        raise
      end

      Thread.new do
        Karafka::Admin.create_topic(
          name,
          *args
        )
      # Ignore if exists, some specs may try to create few times
      rescue Rdkafka::RdkafkaError => e
        (e.code == :topic_already_exists) ? nil : raise
      end
    end.each(&:join)
  end
ensure
  lock.close
end

# Waits until block yields true
# @param mode [Symbol] mode in which we are operating
# @param sleep [Float] how long to sleep between re-checks
def wait_until(mode: :server, sleep: 0.01)
  started_at = Time.now
  stop = false

  # In swarm mode, wait for the supervisor to finish forking before evaluating the block.
  # Without this, block code that creates rdkafka handles (e.g. Admin.read_topic) can race
  # with Process.fork — the child inherits the handle whose polling thread is dead, causing
  # NativeKafka#close to hang forever in the finalizer on a stuck @operations_in_progress.
  if mode == :swarm
    sleep(sleep) until Karafka::App.supervising? || (Time.now - started_at) > 240
  end

  until stop
    stop = yield

    # Stop if it was running for 4 minutes and nothing changed
    # This prevent from hanging in case of specs instability
    if (Time.now - started_at) > 240

      raise StandardError, "Execution expired"
    end

    sleep(sleep)
  end

  case mode
  when :server
    Karafka::Server.stop
  when :swarm
    Process.kill("TERM", Process.pid)
  else
    raise Karafka::Errors::UnsupportedCaseError, mode
  end

  # Give it enough time to start the stopping process before everything stops
  # For some tasks where this code does not run in a background thread we might stop whole process
  # too fast, not giving Karafka (in a background thread) enough time to do all the things
  sleep(5)
end

# Starts Karafka and waits until the block evaluates to true. Then it stops Karafka.
# @param mode [Symbol] `:server` or `:swarm` depending on how we want to run
# @param reset_status [Boolean] should we reset the server status to initializing after the
#   shutdown. This allows us to run server multiple times in the same process, making some
#   integration specs much easier to run
# @param sleep [Float] how long to sleep between re-checks. Useful when wanting to perform heavy
#   operations on checks but not to overload with them the process.
def start_karafka_and_wait_until(mode: :server, reset_status: false, sleep: 0.01, &block)
  Thread.new { wait_until(mode: mode, sleep: sleep, &block) }

  case mode
  when :server
    Karafka::Server.execution_mode.standalone!
    Karafka::Server.run
  when :swarm
    Karafka::Server.execution_mode.supervisor!
    Karafka::Swarm::Supervisor.new.run
  else
    raise Karafka::Errors::UnsupportedCaseError, mode
  end

  return unless reset_status

  Karafka::App.config.internal.status.reset!
  # Listeners have their own state and need to be moved back to be restarted
  Karafka::Server.listeners.each(&:pending!)
  # Since manager is for the whole lifecycle of the process, it needs to be re-created
  manager_class = Karafka::App.config.internal.connection.manager.class
  Karafka::App.config.internal.connection.manager = manager_class.new
end

# Retries a block that tolerates transient Kafka errors, backing off between attempts. Useful
# for operations that reach internal/lazily-created topics (e.g. `__consumer_offsets`) whose
# partition leader may still be under election on a freshly started broker. Such calls raise
# retriable errors like `not_leader_for_partition` that are broker startup races, not failures.
# Only the given transient codes are retried; any other error is re-raised immediately so real
# failures still surface.
# @param attempts [Integer] how many times to try before giving up
# @param backoff [Float] how long to sleep between attempts
# @param codes [Array<Symbol>] rdkafka error codes to treat as transient and retry
# @return [Object] whatever the block returns on success
def with_transient_retry(
  attempts: 10,
  backoff: 0.5,
  codes: %i[not_leader_for_partition leader_not_available unknown_topic_or_part]
)
  yield
rescue Rdkafka::RdkafkaError => e
  raise unless codes.include?(e.code)
  raise if (attempts -= 1) <= 0

  sleep(backoff)
  retry
end

# Sleeps until Karafka has an assignment on requested topics
# @param topics [Array<String>] list of topics for which assignments we wait
def wait_for_assignments(*topics)
  topics << DT.topic if topics.empty?

  unless @topics_assignments_subscribed
    Karafka.monitor.subscribe("statistics.emitted") do |event|
      next unless topics.all? do |topic|
        event[:statistics]["topics"].key?(topic)
      end

      DT[:topics_assignments_ready] = true
    end
  end

  # prevent re-subscribe in a loop
  @topics_assignments_subscribed = true

  sleep(0.1) until DT.key?(:topics_assignments_ready)

  # We wait after the assignment so we're sure polling have happened
  sleep(1)
end

# Sends data to Kafka in a sync way
# @param topic [String] topic name
# @param payload [String, nil] data we want to send
# @param details [Hash] other details
def produce(topic, payload, details = {})
  Karafka::App.producer.produce_sync(
    **details,
    topic: topic,
    payload: payload
  )
end

# Sends multiple messages to kafka efficiently
# @param topic [String] topic name
# @param payloads [Array<String, nil>] data we want to send
# @param details [Hash] other details
def produce_many(topic, payloads, details = {})
  messages = payloads.map { |payload| details.merge(topic: topic, payload: payload) }

  Karafka::App.producer.produce_many_sync(messages)
end

# Two basic helpers for assertion checking. Since we use only those, it was not worth adding
# another gem

AssertionFailedError = Class.new(StandardError)

# How many characters of an inspected value an assertion failure shows. The runner reads a
# failed spec's stderr only after it exits, so a message above the pipe buffer could block it
ASSERTION_VALUE_LIMIT = 10_000

# @param value [Object] value to show in an assertion failure
# @return [String] the value inspected, cut to ASSERTION_VALUE_LIMIT characters
def assertion_inspect(value)
  inspected = value.inspect
  return inspected if inspected.size <= ASSERTION_VALUE_LIMIT

  "#{inspected[0, ASSERTION_VALUE_LIMIT]}... (#{inspected.size} characters)"
end

# Checks that what we've received and expected is equal
#
# @param expected [Object] what we expect
# @param received [Object] what we've received
# @param message [Object] details to add upon failure, after the expected and received values.
#   If not present, the data collector data will be printed
def assert_equal(expected, received, message = DT)
  return if expected == received

  raise AssertionFailedError, [
    "expected: #{assertion_inspect(expected)}",
    "received: #{assertion_inspect(received)}",
    message
  ].compact.join("\n")
end

# A shortcut to `assert_equal(true, value)` as often we check if something is true
# @param received [Boolean] true or false
# @param message [String] message we want to pass upon failure. If not present, the data
#   collector data will be printed
def assert(received, message = DT)
  assert_equal(true, received, message)
end

# Checks that what we've received and what we do not expect is not equal
#
# @param not_expected [Object] what we do not expect
# @param received [Object] what we've received
def assert_not_equal(not_expected, received)
  return if not_expected != received

  raise AssertionFailedError,
    "#{assertion_inspect(received)} equals to #{assertion_inspect(not_expected)}"
end

# Checks if two ranges do not overlap
#
# @param range_a [Range]
# @param range_b [Range]
def assert_no_overlap(range_a, range_b)
  assert(
    !(range_b.begin <= range_a.end && range_a.begin <= range_b.end),
    [range_a, range_b, DT]
  )
end

# @param file_path [String] path within fixtures dir to the expected file
# @return [String] fixture file content
def fixture_file(file_path)
  File.read(
    File.join(
      Karafka.gem_root,
      "spec",
      "support",
      "fixtures",
      file_path
    )
  )
end

# Checks if a given constant can be accessed
# @param const_name [String] string with potential class / module name
# @return [Boolean] true if accessible
def const_visible?(const_name)
  Kernel.const_get(const_name)
  true
rescue NameError
  false
end

# Captures stdout. Useful for specs that print out stuff that we want to check
def capture_stdout
  original_stdout = $stdout
  $stdout = StringIO.new
  yield
  $stdout.string
ensure
  $stdout = original_stdout
end
