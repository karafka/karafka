# frozen_string_literal: true

describe_current do
  let(:colorized) { colorized_class.new }

  let(:colorized_class) do
    Class.new do
      include Karafka::Helpers::Colorize
    end
  end

  describe "#green" do
    let(:string) { rand.to_s }

    it "expect to colorize given string" do
      assert_equal "\033[0;32m#{string}\033[0m", colorized.green(string)
    end
  end

  describe "#red" do
    let(:string) { rand.to_s }

    it "expect to colorize given string" do
      assert_equal "\033[0;31m#{string}\033[0m", colorized.red(string)
    end
  end

  describe "#yellow" do
    let(:string) { rand.to_s }

    it "expect to colorize given string" do
      assert_equal "\033[1;33m#{string}\033[0m", colorized.yellow(string)
    end
  end

  describe "#grey" do
    let(:string) { rand.to_s }

    it "expect to colorize given string" do
      assert_equal "\e[38;5;244m#{string}\e[0m", colorized.grey(string)
    end
  end
end
