# frozen_string_literal: true

describe_current do
  describe "#KAFKA_IDS_REGEXP" do
    let(:match) { input.match? described_class::KAFKA_IDS_REGEXP }

    context "when name is valid" do
      let(:input) { "name" }

      it { assert_same true, match }
    end

    context "when name is invalid" do
      let(:input) { "$%^&*" }

      it { assert_same false, match }
    end

    context "when only the first line is valid" do
      let(:input) { "name\n$%^&*" }

      it { assert_same false, match }
    end

    context "when it ends with a new line" do
      let(:input) { "name\n" }

      it { assert_same false, match }
    end

    context "when it is a dot" do
      let(:input) { "." }

      it { assert_same true, match }
    end

    context "when it is longer than 249 characters" do
      let(:input) { "a" * 250 }

      it { assert_same true, match }
    end
  end

  describe "#TOPIC_REGEXP" do
    it { assert_equal described_class::KAFKA_IDS_REGEXP, described_class::TOPIC_REGEXP }
  end

  describe "#TOPIC_NAME_REGEXP" do
    let(:match) { input.match? described_class::TOPIC_NAME_REGEXP }

    context "when topic name is valid" do
      let(:input) { "my-topic_1.events" }

      it { assert_same true, match }
    end

    context "when topic name is invalid" do
      let(:input) { "$%^&*" }

      it { assert_same false, match }
    end

    context "when only the first line is valid" do
      let(:input) { "name\n$%^&*" }

      it { assert_same false, match }
    end

    context "when it is empty" do
      let(:input) { "" }

      it { assert_same false, match }
    end

    context "when it is a dot" do
      let(:input) { "." }

      it { assert_same false, match }
    end

    context "when it is a double dot" do
      let(:input) { ".." }

      it { assert_same false, match }
    end

    context "when it starts with dots" do
      let(:input) { "..name" }

      it { assert_same true, match }
    end

    context "when it is 249 characters long" do
      let(:input) { "a" * 249 }

      it { assert_same true, match }
    end

    context "when it is longer than 249 characters" do
      let(:input) { "a" * 250 }

      it { assert_same false, match }
    end
  end
end
