# frozen_string_literal: true

describe_current do
  describe "#register and #verify!" do
    after do
      # Remove test constraints not to pollute other specs (registrations are global)
      constraints = described_class.send(:constraints)
      constraints[:load].delete(:test_load)
      constraints[:config].delete(:test_config)
    end

    it "rejects unknown phases on registration" do
      assert_raises(Karafka::Errors::UnsupportedCaseError) { described_class.register(:test_load, phase: :boot) {} }
    end

    it "rejects unknown phases on verification" do
      assert_raises(Karafka::Errors::UnsupportedCaseError) { described_class.verify!(:boot) }
    end

    it "runs only the constraints of the requested phase" do
      ran = []
      described_class.register(:test_load, phase: :load) { ran << :load }
      described_class.register(:test_config, phase: :config) { ran << :config }

      described_class.verify!(:load)

      assert_equal %i[load], ran
    end

    it "passes the config to config-phase constraints" do
      received = nil
      described_class.register(:test_config, phase: :config) { |config| received = config }

      described_class.verify!(:config, :fake_config)

      assert_equal :fake_config, received
    end

    it "overwrites a re-registered constraint instead of accumulating it" do
      runs = 0
      described_class.register(:test_config, phase: :config) { runs += 1 }
      described_class.register(:test_config, phase: :config) { runs += 1 }

      described_class.verify!(:config, nil)

      assert_equal 1, runs
    end
  end

  describe "karafka-web load constraint" do
    context "when karafka/web is not used" do
      before { described_class.stubs(:require_version).returns(false) }

      it "does not raise an error" do
        described_class.verify!
      end
    end

    context "when karafka/web is used" do
      # karafka-web is loaded when an earlier test verified the real constraints
      let(:original_web) { Karafka.const_get(:Web) if Karafka.const_defined?(:Web) }

      before do
        original_web
        described_class.stubs(:require_version).returns(true)
        replace_web(Module.new)
        Karafka::Web.const_set(:VERSION, web_version)
      end

      after { replace_web(original_web) }

      def replace_web(web)
        Karafka.class_eval { remove_const(:Web) } if Karafka.const_defined?(:Web)
        Karafka.const_set(:Web, web) if web
      end

      context "with version lower than 0.8.0" do
        let(:expected_error) { Karafka::Errors::DependencyConstraintsError }
        let(:web_version) { "0.7.99" }

        it "raises a DependencyConstraintsError" do
          assert_raises(expected_error) { described_class.verify! }
        end
      end

      context "with version 1.0.0.rc2 or higher" do
        %w[1.0.0.rc2 1.0.0 1.1.0].each do |version|
          context "when version is #{version}" do
            let(:web_version) { version }

            it { described_class.verify! }
          end
        end
      end
    end
  end
end
