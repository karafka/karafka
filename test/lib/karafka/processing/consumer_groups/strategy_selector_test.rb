# frozen_string_literal: true

describe_current do
  let(:selected_strategy) { described_class.new.find(topic) }
  let(:topic) { build(:routing_topic) }

  context "when no features enabled" do
    it { assert_equal Karafka::Processing::ConsumerGroups::Strategies::Default, selected_strategy }
  end

  context "when manual offset management is on" do
    before { topic.manual_offset_management(true) }

    it { assert_equal Karafka::Processing::ConsumerGroups::Strategies::Mom, selected_strategy }
  end

  context "when dead letter queue is on" do
    before { topic.dead_letter_queue(topic: "dead") }

    it { assert_equal Karafka::Processing::ConsumerGroups::Strategies::Dlq, selected_strategy }
  end

  context "when dead letter queue is on with mom" do
    before do
      topic.dead_letter_queue(topic: "dead")
      topic.manual_offset_management(true)
    end

    it { assert_equal Karafka::Processing::ConsumerGroups::Strategies::DlqMom, selected_strategy }
  end

  context "when dead letter queue is on with mom and aj" do
    before do
      topic.active_job(true)
      topic.dead_letter_queue(topic: "dead")
      topic.manual_offset_management(true)
    end

    it { assert_equal Karafka::Processing::ConsumerGroups::Strategies::AjDlqMom, selected_strategy }
  end

  context "when mom is on with aj" do
    before do
      topic.active_job(true)
      topic.manual_offset_management(true)
    end

    it { assert_equal Karafka::Processing::ConsumerGroups::Strategies::AjMom, selected_strategy }
  end

  # Those specs make sure, that every expected features combination has a matching strategy
  # That way when we add a new feature, we can ensure, that all the combinations of features are
  # usable with it or that a given combination is one of the not supported or not needed
  #
  # We also need to prevent a case where a given combination would be defined twice by mistake, etc
  describe "strategies presence vs. features combinations" do
    let(:selector) { described_class.new }

    # Combinations that for any reason are not supported
    let(:not_used_combinations) do
      [
        # Active Job is always with manual offset management
        %i[active_job],
        # ActiveJob is always with MoM and when with DLQ, also MoM is needed
        %i[active_job dead_letter_queue]
      ]
    end

    let(:combinations) do
      combinations = []

      features = described_class::SUPPORTED_FEATURES

      features.size.times.each do |i|
        combinations += features.combination(i + 1).to_a
      end

      combinations.each(&:sort!)
      combinations.uniq!
      combinations
    end

    it "expect each features combination to be supported expect the explicitly ignored" do
      combinations.each do |combination|
        matching_strategies = selector.strategies.select do |strategy|
          strategy::FEATURES.sort == combination
        end

        next if not_used_combinations.any? { |not_used| not_used.sort == combination }

        # Each combination of features should always have one matching strategy
        assert_equal 1, matching_strategies.size
      end
    end
  end
end
