# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      dead_letter_queue: {
        active: true,
        topic: "deads",
        max_retries: 5,
        independent: false,
        transactional: true,
        dispatch_method: :produce_async,
        marking_method: :mark_as_consumed,
        mark_after_dispatch: nil
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when active flag is not boolean" do
    before { config[:dead_letter_queue][:active] = rand }

    it { refute_predicate check, :success? }
  end

  context "when independent flag is not boolean" do
    before { config[:dead_letter_queue][:independent] = rand }

    it { refute_predicate check, :success? }
  end

  context "when transactional flag is not boolean" do
    before { config[:dead_letter_queue][:transactional] = rand }

    it { refute_predicate check, :success? }
  end

  context "when topic is in an invalid format" do
    before { config[:dead_letter_queue][:topic] = '#$%^&*(' }

    it { refute_predicate check, :success? }
  end

  context "when topic has an invalid second line" do
    before { config[:dead_letter_queue][:topic] = "ok\nbad topic!" }

    it { refute_predicate check, :success? }
  end

  context "when topic is a dot" do
    before { config[:dead_letter_queue][:topic] = "." }

    it { refute_predicate check, :success? }
  end

  context "when topic is longer than 249 characters" do
    before { config[:dead_letter_queue][:topic] = "a" * 250 }

    it { refute_predicate check, :success? }
  end

  context "when topic is not a string" do
    before { config[:dead_letter_queue][:topic] = 0 }

    it { refute_predicate check, :success? }
  end

  context "when topic is a false" do
    before { config[:dead_letter_queue][:topic] = false }

    it { assert_predicate check, :success? }
  end

  context "when dispatch_method is not any of methods" do
    before { config[:dead_letter_queue][:dispatch_method] = false }

    it { refute_predicate check, :success? }
  end

  context "when marking_method is not any of methods" do
    before { config[:dead_letter_queue][:marking_method] = false }

    it { refute_predicate check, :success? }
  end

  context "when mark_after_dispatch is not any of expected" do
    before { config[:dead_letter_queue][:mark_after_dispatch] = rand }

    it { refute_predicate check, :success? }
  end

  context "when max_retries is not an integer" do
    before { config[:dead_letter_queue][:max_retries] = "invalid" }

    it { refute_predicate check, :success? }
  end

  context "when max_retries is less than zero" do
    before { config[:dead_letter_queue][:max_retries] = -1 }

    it { refute_predicate check, :success? }
  end

  context "when max_retries is zero" do
    before { config[:dead_letter_queue][:max_retries] = 0 }

    it { assert_predicate check, :success? }
  end

  context "when topic is nil and not active" do
    before do
      config[:dead_letter_queue][:topic] = nil
      config[:dead_letter_queue][:active] = false
    end

    it { assert_predicate check, :success? }
  end
end
