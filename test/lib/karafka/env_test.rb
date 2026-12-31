# frozen_string_literal: true

describe_current do
  let(:karafka_env) { described_class.new }

  describe "#initialize" do
    context "when we dont have any ENVs that we can use" do
      # Real ENV changes, as Ruby 4.1 does not let Mocha stub ENV
      let(:original_envs) { ENV.to_h.slice("KARAFKA_ENV", "RACK_ENV", "RAILS_ENV") }

      before { original_envs.each_key { |key| ENV.delete(key) } }

      after { ENV.update(original_envs) }

      it "expect to use default" do
        assert_equal "development", karafka_env
      end
    end
  end

  describe "#respond_to? with missing" do
    context "when we check for regular existing methods" do
      %w[
        chop
        upcase!
      ].each do |method_name|
        it "expect not to respond to those" do
          assert_same true, karafka_env.respond_to?(method_name)
        end
      end
    end

    context "when we check for regular named non-existing methods" do
      %w[
        supermethod
        extra_other
      ].each do |method_name|
        it "expect not to respond to those" do
          assert_same false, karafka_env.respond_to?(method_name)
        end
      end
    end

    context "when we check for questionmark environmentable methods" do
      %w[
        test?
        production?
        development?
        unknown?
      ].each do |method_name|
        it "expect not to respond to those" do
          assert_same true, karafka_env.respond_to?(method_name)
        end
      end
    end
  end

  %w[
    production test development
  ].each do |env|
    context "when environment: #{env}" do
      before { karafka_env.replace(env) }

      it { assert_same true, karafka_env.public_send(:"#{env}?") }
    end
  end

  %w[
    unknown
    unset
    invalid
  ].each do |env|
    context "when environment: #{env}" do
      it { assert_same false, karafka_env.public_send(:"#{env}?") }
    end
  end
end
