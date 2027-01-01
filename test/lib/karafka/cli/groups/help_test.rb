# frozen_string_literal: true

describe_current do
  let(:help) { described_class.new }

  describe "#call" do
    let(:printed) { [] }

    before do
      lines = printed
      help.stubs(:puts).with { |text| lines << text }
    end

    it "returns false" do
      assert_same false, help.call
    end

    it "lists the actions, options and examples" do
      help.call

      [
        "align        # Aligns configs of all declarative consumer and share groups",
        "help         # Describes available groups management commands",
        "plan         # Plans groups configs alignment and prints changes to be applied",
        "--detailed-exitcode",
        "--delete-undeclared",
        "karafka groups align --delete-undeclared",
        "Group configs need Kafka 4.0+."
      ].each do |text|
        assert_includes printed.first, text
      end
    end
  end
end
