# frozen_string_literal: true

describe_current do
  let(:builder) { described_class.new }
  let(:executor) { build(:processing_executor) }

  describe "#consume" do
    it do
      job = builder.consume(executor, [])

      assert_kind_of Karafka::Processing::ConsumerGroups::Jobs::Consume, job
    end
  end

  describe "#eofed" do
    it do
      job = builder.eofed(executor)

      assert_kind_of Karafka::Processing::ConsumerGroups::Jobs::Eofed, job
    end
  end

  describe "#revoked" do
    it do
      job = builder.revoked(executor)

      assert_kind_of Karafka::Processing::ConsumerGroups::Jobs::Revoked, job
    end
  end

  describe "#shutdown" do
    it do
      job = builder.shutdown(executor)

      assert_kind_of Karafka::Processing::ConsumerGroups::Jobs::Shutdown, job
    end
  end
end
