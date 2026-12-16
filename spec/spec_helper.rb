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
  # Allow OpenStruct usage only in specs
  next if warning.include?("OpenStruct use") && warning.include?("/spec/")
  next if warning.include?("vendor/")
  next if warning.include?("rspec_locator.rb")
  next if warning.include?("fixture_file")
  next if warning.include?("Ractor") && warning.include?("experimental")

  raise "Warning in your code: #{warning}"
end

ENV["KARAFKA_ENV"] = "test"
$LOAD_PATH.unshift(File.dirname(__FILE__))
$LOAD_PATH.unshift(File.join(File.dirname(__FILE__), "..", "lib"))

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

# Are we running regular specs or pro specs
SPECS_TYPE = ENV.fetch("SPECS_TYPE", "default")

# Don't include unnecessary stuff into rcov
SimpleCov.start do
  skip "/vendor/"
  skip "/gems/"
  skip "/.bundle/"
  skip "/doc/"
  skip "/spec/"
  skip "/config/"
  skip "/lib/karafka/railtie"
  skip "/lib/karafka/patches"
  # We do not spec strategies here. We do it via integration test suite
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

  # enable_coverage :branch
  command_name [SPECS_TYPE, ARGV].flatten.join("-")
  merge_timeout 3600
end

# Require total coverage after running both regular and pro
SimpleCov.minimum_coverage(91.0) if SPECS_TYPE == "pro"

Dir["#{File.dirname(__FILE__)}/support/**/*.rb"].each { |f| require f }

RSpec.configure do |config|
  config.include FactoryBot::Syntax::Methods
  config.disable_monkey_patching!
  config.order = :random

  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  # Specs tagged `jruby_unsupported: <reason>` need an OpenSSL feature that JRuby-OpenSSL lacks.
  # They are excluded only where the feature is missing:
  # - :envelope - no `PKey::RSA#encrypt` and `#decrypt`, needed by the Pro envelope mode
  # - :openssl_version - the openssl gem is older than 3.0 (JRuby-OpenSSL reports 2.2.3)
  # - :rsa_error - jruby-openssl older than 0.19.4 raises a Java exception instead of
  #   `OpenSSL::PKey::PKeyError` for RSA input that is too large
  config.filter_run_excluding(
    jruby_unsupported: lambda do |reason|
      case reason
      when :envelope
        !OpenSSL::PKey::RSA.method_defined?(:encrypt)
      when :openssl_version
        Gem::Version.new(OpenSSL::VERSION) < Gem::Version.new("3.0.0")
      when :rsa_error
        defined?(JOpenSSL::VERSION) &&
          Gem::Version.new(JOpenSSL::VERSION) < Gem::Version.new("0.19.4")
      end
    end
  )

  config.before do |example|
    # When we test things, we subscribe sometimes with one-off monitors, they need to always be
    # cleared not to spam and break test-suit
    Karafka.monitor.notifications_bus.clear

    next unless example.metadata[:type] == :pro

    Karafka::Pro::Loader.pre_setup_all(Karafka::App.config)
  end

  config.after do
    Karafka::App.routes.clear
    Karafka::App.declaratives.repository.clear
    Karafka.monitor.notifications_bus.clear
    Karafka::App.config.internal.routing.activity_manager.clear
    Karafka::Processing::ConsumerGroups::InlineInsights::Tracker.clear
    Karafka::App.config.pause.timeout = 1
    Karafka::App.config.pause.max_timeout = 1
    Karafka::App.config.pause.with_exponential_backoff = false
  end

  config.after(:suite) do
    PRODUCERS.regular.close
    PRODUCERS.transactional.close
  end
end

require "karafka"
require "active_job/karafka"
require "karafka/pro/loader"

# This will make all the pro components visible but will not use them anywhere
Karafka::Pro::Loader.require_all if ENV["SPECS_TYPE"] == "pro"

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

RSpec.extend RSpecLocator.new(__FILE__)

# Alias for two producers that we need in specs. Regular one that is not transactional and the
# other one that is transactional for transactional specs
Producers = Struct.new(:regular, :transactional, keyword_init: true)
PRODUCERS = Producers.new(
  regular: Karafka.producer,
  transactional: WaterDrop::Producer.new do |p_config|
    p_config.kafka = Karafka::Setup::AttributesMap.producer(Karafka::App.config.kafka.dup)
    p_config.kafka[:"transactional.id"] = SecureRandom.uuid
    p_config.logger = Karafka::App.config.logger
  end
).freeze

# We by default use the default listeners for specs to check how they work and that
# they don't not break anything
Karafka.monitor.subscribe(Karafka::Instrumentation::LoggerListener.new)
Karafka.monitor.subscribe(Karafka::Instrumentation::ProctitleListener.new)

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

# Generates a Kafka topic name with a spec file fingerprint for traceability.
# The 6-char hash in the middle identifies the originating spec file, making it possible to trace
# Kafka warnings back to the test that created the topic.
# Uses a relative path so the hash is consistent across local dev and CI environments.
# Format: it-{SPEC_HASH}-{RANDOM_UUID}
#
# @return [String] fingerprinted topic name
def generate_topic_name
  spec_file = File.expand_path(caller_locations(1, 1).first.path)
  relative_path = spec_file.sub("#{Karafka.gem_root}/", "")
  hash = Digest::MD5.hexdigest(relative_path)[0, 6]
  "it-#{hash}-#{SecureRandom.uuid}"
end

# We need to clear argv because otherwise we would get reports on invalid options for CLI specs
ARGV.clear
