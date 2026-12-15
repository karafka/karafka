# frozen_string_literal: true

describe_current do
  let(:job_class) do
    Class.new do
      extend Karafka::ActiveJob::JobExtensions
    end
  end

  context "when we define job options" do
    let(:option_setup) { job_class.karafka_options(args) }

    let(:args) { { 1 => 2 } }

    before do
      Karafka::App.config.internal.active_job.job_options_contract
        .stubs(:validate!)
        .with(args, scope: %w[active_job])
    end

    it "expect to run the contract and assing" do
      assert_equal args, option_setup
    end
  end
end
