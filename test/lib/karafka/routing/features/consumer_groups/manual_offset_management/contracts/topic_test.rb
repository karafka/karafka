# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      manual_offset_management: {
        active: true
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when active flag is not boolean" do
    before { config[:manual_offset_management][:active] = rand }

    it { refute_predicate check, :success? }
  end
end
