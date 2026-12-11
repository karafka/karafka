# frozen_string_literal: true

describe_current do
  let(:help_topics) { described_class.new }

  describe "#call" do
    let(:printed) { [] }

    before do
      lines = printed
      # Suppress console output during tests
      help_topics.stubs(:puts).with { |text| lines << text }
    end

    it "displays the help message and returns false" do
      refute help_topics.call
    end

    it "outputs the complete help text with all commands" do
      help_topics.call

      expected_commands = [
        "align        # Aligns configuration of all declarative topics based on definitions",
        "create       # Creates topics with appropriate settings",
        "delete       # Deletes all topics defined in the routes",
        "health       # Checks topics health and replication settings (Pro only)",
        "help         # Describes available topics management commands",
        "migrate      # Creates missing topics, repartitions existing and aligns configuration",
        "plan         # Plans migration process and prints changes to be applied",
        "repartition  # Adds additional partitions to topics with fewer partitions than expected",
        "reset        # Deletes and re-creates all topics"
      ]

      expected_commands.each do |command_line|
        assert(printed.any? { |text| text.include?(command_line) })
      end
    end

    it "outputs options section with detailed exit code information" do
      help_topics.call

      assert(printed.any? { |text| text.include?("--detailed-exitcode  # Provides detailed exit codes") })
    end

    it "outputs examples section with common usage patterns" do
      help_topics.call

      expected_examples = [
        "karafka topics create",
        "karafka topics plan --detailed-exitcode",
        "karafka topics migrate",
        "karafka topics align",
        "karafka topics health"
      ]

      expected_examples.each do |example|
        assert(printed.any? { |text| text.include?(example) })
      end
    end

    it "outputs the cluster limitation note" do
      help_topics.call

      assert(printed.any? { |text| text.include?("Note: All admin operations run on the default cluster only.") })
    end

    it "outputs the complete help structure with proper sections" do
      help_topics.call

      assert(printed.any? { |text| text.include?("Karafka topics commands:") })
      assert(printed.any? { |text| text.include?("Options:") })
      assert(printed.any? { |text| text.include?("Examples:") })
    end

    context "when called multiple times" do
      it "consistently returns false" do
        refute help_topics.call
        refute help_topics.call
        refute help_topics.call
      end

      it "outputs help text each time" do
        3.times { help_topics.call }

        assert_equal 3, printed.size
      end
    end

    context "when checking output format" do
      it "outputs a single heredoc string" do
        help_topics.call

        # Should be called exactly once with the full help text
        assert_equal 1, printed.size
      end

      it "includes all required sections in the output" do
        help_topics.call

        # Capture the argument passed to puts
        output = nil
        help_topics.stubs(:puts).with { |arg| output = arg }
        help_topics.call

        assert_includes output, "Karafka topics commands:"
        assert_includes output, "Options:"
        assert_includes output, "Examples:"
        assert_includes output, "Note:"
      end
    end

    context "when verifying return value semantics" do
      it "returns false to indicate no changes were applied" do
        # The help command should return false to indicate with exit code 0
        # that no changes were applied, consistent with other Karafka CLI commands
        refute help_topics.call
      end

      it "returns boolean false specifically, not nil" do
        result = help_topics.call
        assert_same false, result
        refute_nil result
      end
    end
  end
end
