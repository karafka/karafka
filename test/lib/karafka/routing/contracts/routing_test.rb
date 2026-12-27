# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(routing) }

  before { Karafka::App.config.strict_declarative_topics = true }

  after { Karafka::App.config.strict_declarative_topics = false }

  context "when there are no routes" do
    let(:routing) { [] }

    it { assert_predicate check, :success? }
  end

  context "when there are topics routes with declaratives without DLQ" do
    let(:routing) do
      [
        {
          topics: [
            {
              name: "topic",
              patterns: { active: false },
              dead_letter_queue: { active: false },
              declaratives: { active: true }
            }
          ]
        }
      ]
    end

    it { assert_predicate check, :success? }
  end

  context "when there are topics routes with inactive declaratives" do
    let(:routing) do
      [
        {
          topics: [
            {
              name: "topic",
              patterns: { active: false },
              dead_letter_queue: { active: false },
              declaratives: { active: false }
            }
          ]
        }
      ]
    end

    it { refute_predicate check, :success? }
  end

  context "when there are pattern topics routes with inactive declaratives" do
    let(:routing) do
      [
        {
          topics: [
            {
              name: "topic",
              patterns: { active: true },
              dead_letter_queue: { active: false },
              declaratives: { active: false }
            }
          ]
        }
      ]
    end

    it { assert_predicate check, :success? }
  end

  context "when there are topics routes with DLQ without declaratives" do
    let(:routing) do
      [
        {
          topics: [
            {
              name: "topic",
              patterns: { active: false },
              dead_letter_queue: { active: true, topic: "dlq" },
              declaratives: { active: false }
            }
          ]
        }
      ]
    end

    it { refute_predicate check, :success? }
  end

  context "when there are topics routes with DLQ with declaratives" do
    let(:routing) do
      [
        {
          topics: [
            {
              name: "topic",
              patterns: { active: false },
              dead_letter_queue: { active: true, topic: "dlq" },
              declaratives: { active: true }
            },
            {
              name: "dlq",
              patterns: { active: false },
              dead_letter_queue: { active: false },
              declaratives: { active: true }
            }
          ]
        }
      ]
    end

    it { assert_predicate check, :success? }
  end

  context "when there are pattern topics routes with DLQ without declaratives" do
    let(:routing) do
      [
        {
          topics: [
            {
              name: "topic",
              patterns: { active: true },
              dead_letter_queue: { active: true, topic: "dlq" },
              declaratives: { active: false }
            },
            {
              name: "dlq",
              patterns: { active: false },
              dead_letter_queue: { active: false },
              declaratives: { active: true }
            }
          ]
        }
      ]
    end

    it { assert_predicate check, :success? }
  end

  context "when there are share-group topics without a declaration" do
    let(:routing) { [{ topics: [{ name: "share-topic" }] }] }

    it { refute_predicate check, :success? }
  end

  context "when there are share-group topics with an inactive declaration" do
    let(:routing) { [{ topics: [{ name: "share-topic" }] }] }

    before { Karafka::App.declaratives.repository.find_or_create("share-topic").active(false) }

    it { refute_predicate check, :success? }
  end

  context "when there are share-group topics with an active declaration" do
    let(:routing) { [{ topics: [{ name: "share-topic" }] }] }

    before { Karafka::App.declaratives.repository.find_or_create("share-topic") }

    it { assert_predicate check, :success? }
  end

  context "when a declared share-group topic has an undeclared DLQ topic" do
    let(:routing) do
      [{ topics: [{ name: "share-topic", dead_letter_queue: { active: true, topic: "dlq" } }] }]
    end

    before { Karafka::App.declaratives.repository.find_or_create("share-topic") }

    it { refute_predicate check, :success? }
  end

  context "when a declared share-group topic has a declared DLQ topic" do
    let(:routing) do
      [{ topics: [{ name: "share-topic", dead_letter_queue: { active: true, topic: "dlq" } }] }]
    end

    before do
      Karafka::App.declaratives.repository.find_or_create("share-topic")
      Karafka::App.declaratives.repository.find_or_create("dlq")
    end

    it { assert_predicate check, :success? }
  end

  context "when a declared share-group topic has a DLQ that dispatches nowhere" do
    let(:routing) do
      [{ topics: [{ name: "share-topic", dead_letter_queue: { active: true, topic: false } }] }]
    end

    before { Karafka::App.declaratives.repository.find_or_create("share-topic") }

    it { assert_predicate check, :success? }
  end

  context "when a declared share-group topic has an inactive DLQ" do
    let(:routing) do
      [{ topics: [{ name: "share-topic", dead_letter_queue: { active: false, topic: nil } }] }]
    end

    before { Karafka::App.declaratives.repository.find_or_create("share-topic") }

    it { assert_predicate check, :success? }
  end

  context "when there are share-group topics without a declaration but not strict" do
    before { Karafka::App.config.strict_declarative_topics = false }

    let(:routing) { [{ topics: [{ name: "share-topic" }] }] }

    it { assert_predicate check, :success? }
  end

  context "when there are topics routes with inactive declaratives but not strict" do
    before { Karafka::App.config.strict_declarative_topics = false }

    let(:routing) do
      [
        {
          topics: [
            {
              name: "topic",
              patterns: { active: false },
              dead_letter_queue: { active: false },
              declaratives: { active: false }
            }
          ]
        }
      ]
    end

    it { assert_predicate check, :success? }
  end
end
