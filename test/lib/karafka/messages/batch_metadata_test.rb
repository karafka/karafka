# frozen_string_literal: true

describe_current do
  # Minitest reserves `metadata`
  let(:batch_metadata) { described_class.new }

  let(:rand_value) { rand }

  describe "#topic" do
    before { batch_metadata["topic"] = rand_value }

    it { assert_equal rand_value, batch_metadata.topic }
  end

  describe "#size" do
    before { batch_metadata["size"] = rand_value }

    it { assert_equal rand_value, batch_metadata.size }
  end

  describe "#partition" do
    before { batch_metadata["partition"] = rand_value }

    it { assert_equal rand_value, batch_metadata.partition }
  end

  describe "#last_offset" do
    before { batch_metadata["last_offset"] = rand_value }

    it { assert_equal rand_value, batch_metadata.last_offset }
  end

  describe "#deserializers" do
    before { batch_metadata["deserializers"] = rand_value }

    it { assert_equal rand_value, batch_metadata.deserializers }
  end

  describe "#first_offset" do
    before { batch_metadata["first_offset"] = rand_value }

    it { assert_equal rand_value, batch_metadata.first_offset }
  end

  describe "#scheduled_at" do
    before { batch_metadata["scheduled_at"] = rand_value }

    it { assert_equal rand_value, batch_metadata.scheduled_at }
  end

  describe "#consumption_lag" do
    let(:created_at) { 2.days.ago }
    let(:processed_at) { 1.days.ago }

    before do
      batch_metadata["created_at"] = created_at
      batch_metadata["processed_at"] = processed_at
    end

    it "expect to calculate it as a distance in between message creation time and processing" do
      assert_equal ((processed_at - created_at) * 1_000).round, batch_metadata.consumption_lag
    end

    context "when processed_at is not set" do
      let(:processed_at) { nil }

      it { assert_equal(-1, batch_metadata.consumption_lag) }
    end
  end

  describe "#processing_lag" do
    let(:scheduled_at) { 2.days.ago }
    let(:processed_at) { 1.days.ago }

    before do
      batch_metadata["scheduled_at"] = scheduled_at
      batch_metadata["processed_at"] = processed_at
    end

    it "expect to calculate it as a distance in between message schedule time and processing" do
      assert_equal ((processed_at - scheduled_at) * 1_000).round, batch_metadata.processing_lag
    end

    context "when processed_at is not set" do
      let(:processed_at) { nil }

      it { assert_equal(-1, batch_metadata.processing_lag) }
    end
  end
end
