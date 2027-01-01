# frozen_string_literal: true

require "bundler/setup"
require "bundler/gem_tasks"
require "minitest/test_task"

specs_type = ENV.fetch("SPECS_TYPE", "regular")

# Forking tests run in their own process, so they do not crash because of librdkafka
fork_tests = %w[
  test/lib/karafka/deserializing/parallel/pool_fork_test.rb
  test/lib/karafka/swarm/node_test.rb
]

Minitest::TestTask.create(:test) do |t|
  t.libs << "test"
  t.libs << "lib"
  t.test_prelude = 'require "test_helper"; require "minitest/autorun"'

  t.test_globs = case specs_type
  when "pro"
    ["test/lib/karafka/pro/**/*_test.rb"]
  when "fork"
    fork_tests
  else
    Dir["test/lib/**/*_test.rb"].reject { |path| path.include?("/pro/") } - fork_tests
  end
end

task default: :test
