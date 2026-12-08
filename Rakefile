# frozen_string_literal: true

require "bundler/setup"
require "bundler/gem_tasks"
require "minitest/test_task"

specs_type = ENV.fetch("SPECS_TYPE", "regular")

Minitest::TestTask.create(:test) do |t|
  t.libs << "test"
  t.libs << "lib"
  t.test_prelude = 'require "test_helper"; require "minitest/autorun"'

  t.test_globs = if specs_type == "pro"
    ["test/lib/karafka/pro/**/*_test.rb"]
  else
    Dir["test/lib/**/*_test.rb"].reject { |path| path.include?("/pro/") }
  end
end

task default: :test
