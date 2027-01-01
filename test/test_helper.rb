# frozen_string_literal: true

require "warning"

if Warning.respond_to?(:categories)
  (Warning.categories - %i[experimental]).each do |cat|
    Warning[cat] = true
  end
end
$VERBOSE = true

Warning.process do |warning|
  next unless warning.include?(Dir.pwd)
  # Allow OpenStruct usage only in tests
  next if warning.include?("OpenStruct use") && warning.include?("/test/")
  next if warning.include?("vendor/")
  next if warning.include?("Ractor") && warning.include?("experimental")
  # Mocha keeps its mock in `@mocha` on each object it stubs, so the stubbed clients get instance
  # variable layouts that the code itself never creates
  next if warning.include?("class Karafka::Connection::ConsumerGroups::Client reached")

  raise "Warning in your code: #{warning}"
end

ENV["KARAFKA_ENV"] = "test"

%w[
  active_support
  singleton
  factory_bot
  ostruct
  simplecov
  tempfile
  zlib
  fugit
].each do |lib|
  require lib
end

# Are we running regular tests or pro tests
SPECS_TYPE = ENV.fetch("SPECS_TYPE", "default")

# Don't include unnecessary stuff into rcov
SimpleCov.start do
  skip "/vendor/"
  skip "/gems/"
  skip "/.bundle/"
  skip "/doc/"
  skip "/test/"
  skip "/config/"
  skip "/lib/karafka/railtie"
  skip "/lib/karafka/patches"
  # We do not test strategies here. We do it via integration test suite
  skip "/lib/karafka/cli/topics/align"
  skip "/lib/karafka/cli/topics/base"
  skip "/lib/karafka/cli/topics/plan"
  skip "/processing/consumer_groups/strategies"
  # Consumers are tested in integrations
  skip "/consumer"
  # CLI commands are also checked via integrations
  skip "/cli/topics.rb"
  skip "/vendors/"

  # Ractor-based parallel deserialization requires Ruby 4.0+ APIs
  # These files are fully covered on the Ruby 4.0 CI run and integration tests
  if RUBY_VERSION < "4.0"
    skip "/lib/karafka/deserializing/parallel/pool.rb"
    skip "/lib/karafka/deserializing/parallel/future.rb"
  end

  # Distinct per run, so bin/check_coverage can merge the results of all the runs
  command_name "minitest-#{SPECS_TYPE}"
  merge_timeout 3600
end

require "minitest/autorun"
require "minitest/spec"
require "mocha/minitest"

Dir["#{__dir__}/support/**/*.rb"].each { |f| require f }

# Provides described_class by walking the describe hierarchy
module MinitestDescribedClass
  def described_class
    self.class.described_class
  end
end

# Replaces constants for the time of one test
module MinitestOverrideConst
  # @param path [String] full name of the constant
  # @param value [Object] value to use until the end of the test
  def override_const(path, value)
    *namespace, name = path.split("::")
    owner = namespace.empty? ? Object : Object.const_get(namespace.join("::"))

    replaced_constants << [owner, name, owner.const_get(name)]
    replace_constant(owner, name, value)
  end

  # Brings back the original values of all the constants that the test replaced
  def restore_constants
    replace_constant(*replaced_constants.pop) until replaced_constants.empty?
  end

  private

  def replaced_constants
    @replaced_constants ||= []
  end

  # Removing the constant first avoids the constant reinitialization warning
  def replace_constant(owner, name, value)
    owner.class_eval { remove_const(name) }
    owner.const_set(name, value)
  end
end

class Minitest::Spec
  include MinitestDescribedClass
  include MinitestOverrideConst
  include FactoryBot::Syntax::Methods

  class << self
    alias_method :context, :describe

    # @return [Class, Module, nil] the closest described class or module
    def described_class
      klass = self

      while klass.respond_to?(:desc)
        return klass.desc if klass.desc.is_a?(Module)

        klass = klass.superclass
      end

      nil
    end
  end
end

Minitest::Spec.class_eval do
  before do
    # When we test things, we subscribe sometimes with one-off monitors, they need to always be
    # cleared not to spam and break the test suite
    Karafka.monitor.notifications_bus.clear

    Karafka::Pro::Loader.pre_setup_all(Karafka::App.config) if SPECS_TYPE == "pro"
  end

  # Minitest::Spec defines `after` as a `teardown` method, so a second global `after` would
  # replace this one: all global cleanup has to stay here
  after do
    restore_constants
    Karafka::App.routes.clear
    Karafka::App.declaratives.repository.clear
    Karafka.monitor.notifications_bus.clear
    Karafka::App.config.internal.routing.activity_manager.clear
    Karafka::Processing::ConsumerGroups::InlineInsights::Tracker.clear
    Karafka::App.config.pause.timeout = 1
    Karafka::App.config.pause.max_timeout = 1
    Karafka::App.config.pause.with_exponential_backoff = false
  end
end

require "karafka"
require "active_job/karafka"
require "karafka/pro/loader"

# This will make all the pro components visible but will not use them anywhere
Karafka::Pro::Loader.require_all if SPECS_TYPE == "pro"

# We extend this manually since it's done by a Railtie that we do not run here
ActiveJob::Base.extend Karafka::ActiveJob::JobExtensions

# Test setup for the framework
module Karafka
  # Configuration for test env
  class App
    setup do |config|
      config.kafka = { "bootstrap.servers": "127.0.0.1:9092" }
      config.client_id = rand.to_s
      config.pause.timeout = 1
      config.pause.max_timeout = 1
      config.pause.with_exponential_backoff = false
    end
  end
end

require "karafka/core/helpers/minitest_locator"
extend Karafka::Core::Helpers::MinitestLocator.new(__FILE__)

# Alias for two producers that we need in tests. Regular one that is not transactional and the
# other one that is transactional for transactional tests
Producers = Struct.new(:regular, :transactional, keyword_init: true)
PRODUCERS = Producers.new(
  regular: Karafka.producer,
  transactional: WaterDrop::Producer.new do |p_config|
    p_config.kafka = Karafka::Setup::AttributesMap.producer(Karafka::App.config.kafka.dup)
    p_config.kafka[:"transactional.id"] = SecureRandom.uuid
    p_config.logger = Karafka::App.config.logger
  end
).freeze

Minitest.after_run do
  PRODUCERS.regular.close
  PRODUCERS.transactional.close
end

# We by default use the default listeners for tests to check how they work and that
# they don't not break anything
Karafka.monitor.subscribe(Karafka::Instrumentation::LoggerListener.new)
Karafka.monitor.subscribe(Karafka::Instrumentation::ProctitleListener.new)

# Generates a Kafka topic name with a test file fingerprint for traceability.
# The 6-char hash in the middle identifies the originating test file, making it possible to trace
# Kafka warnings back to the test that created the topic.
# Uses a relative path so the hash is consistent across local dev and CI environments.
# Format: it-{TEST_HASH}-{RANDOM_UUID}
#
# @return [String] fingerprinted topic name
def generate_topic_name
  test_file = File.expand_path(caller_locations(1, 1).first.path)
  relative_path = test_file.sub("#{Karafka.gem_root}/", "")
  hash = Digest::MD5.hexdigest(relative_path)[0, 6]
  "it-#{hash}-#{SecureRandom.uuid}"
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

# Some operations in Kafka, like topics creation can finish successfully but cluster on a loaded
# machine may still perform some internal operations. In such cases, when using transactional
# producer, state may be refreshed during transaction causing critical errors.
#
# We can run this when waiting is needed to ensure state stability.
def wait_if_needed
  return unless ENV.key?("CI")

  sleep(1)
end
