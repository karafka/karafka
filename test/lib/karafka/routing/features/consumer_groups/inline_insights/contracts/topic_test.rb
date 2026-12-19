# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      inline_insights: {
        active: true
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when active flag is not boolean" do
    before { config[:inline_insights][:active] = rand }

    it { refute_predicate check, :success? }
  end
end
