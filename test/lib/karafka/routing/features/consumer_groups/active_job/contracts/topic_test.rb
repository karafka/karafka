# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      active_job: {
        active: false
      },
      manual_offset_management: {
        active: true
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  # ActiveJob is loaded for tests, we check the non-loaded spec in the integrations suite
  context "when its a topic tagged with active job usage and ActiveJob visible" do
    before { config[:active_job][:active] = true }

    it { assert_predicate check, :success? }
  end

  context "when someone tries to use ActiveJob without manual offset management" do
    before do
      config[:active_job][:active] = true
      config[:manual_offset_management][:active] = false
    end

    it { refute_predicate check, :success? }
  end

  context "when ActiveJob::Base is missing and ActiveJob active" do
    before do
      config[:active_job][:active] = true
      Object.stubs(:const_defined?).with("ActiveJob::Base").returns(false)
    end

    it { refute_predicate check, :success? }
  end
end
