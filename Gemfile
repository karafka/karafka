# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "rake"

# Karafka gem does not require activejob, karafka-web or fugit to work
# They are added here because they are part of the integration suite
# Since some of those are only needed for some specs, they should never be required automatically
group :integrations, :test do
  gem "fugit", require: false
  gem "stringio"
  gem "warning"
end

group :integrations do
  gem "activejob", require: false
  gem "karafka-testing", ">= 2.6.2", require: false
  gem "karafka-web", ">= 1.0.0.rc2", require: false
  gem "rspec", require: false
end

group :test do
  gem "factory_bot"
  gem "minitest"
  gem "mocha"
  gem "ostruct"
  # Coverage runs only on Ruby 4.1, so SimpleCov may drop support for older versions we test on
  gem "simplecov", install_if: -> { RUBY_ENGINE == "ruby" && RUBY_VERSION.start_with?("4.1.") }
end
