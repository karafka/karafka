# frozen_string_literal: true

describe_current do
  it { assert_operator described_class, :<, Karafka::Routing::Features::Base }

  describe ".post_setup" do
    let(:config) { Karafka::App.config }
    let(:pool) { Karafka::Deserializing::Parallel::Pool.instance }

    context "when parallel deserialization is disabled" do
      before { config.deserializing.parallel.stubs(:active).returns(false) }

      it "does nothing" do
        pool.expects(:start).never

        described_class.post_setup(config)
      end
    end

    context "when parallel deserialization is enabled" do
      before { config.deserializing.parallel.stubs(:active).returns(true) }

      if RUBY_VERSION < "4.0"
        it "raises UnsupportedOptionError on Ruby < 4.0" do
          error = assert_raises(Karafka::Errors::UnsupportedOptionError) do
            described_class.post_setup(config)
          end

          assert_match(/Parallel deserializing requires Ruby 4\.0\+/, error.message)
        end
      else
        it "starts the Ractor pool" do
          config.deserializing.parallel.stubs(concurrency: 4, min_payloads: 50)
          pool.expects(:start).with(4, min_payloads: 50)

          described_class.post_setup(config)
        end
      end
    end
  end
end
