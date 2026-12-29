# frozen_string_literal: true

describe_current do
  let(:supervisor) { described_class.new }

  describe "#run" do
    context "when fork is not supported" do
      let(:process) { Karafka::App.config.internal.process }
      let(:monitor) { Karafka::App.config.monitor }
      let(:original_respond_to) { Process.method(:respond_to?) }
      let(:calls) { Hash.new { |hash, key| hash[key] = [] } }
      let(:errors) { [] }

      before do
        respond_to = original_respond_to

        Process.define_singleton_method(:respond_to?) do |name, *args|
          (name == :fork) ? false : respond_to.call(name, *args)
        end

        Karafka.producer.stubs(:close).with { |*args| calls[:close] << args }
        Rdkafka::Bindings.stubs(:rd_kafka_global_init).with { |*args| calls[:global_init] << args }
        process.stubs(:on_sigint).with { |*args| calls[:on_sigint] << args }
        monitor.subscribe("error.occurred") { |event| errors << event }
      end

      after { Process.singleton_class.remove_method(:respond_to?) }

      it "raises an unsupported option error" do
        error = assert_raises(Karafka::Errors::UnsupportedOptionError) { supervisor.run }
        assert_equal RUBY_ENGINE, error.message
      end

      it "does not close the producer or init librdkafka" do
        assert_raises(Karafka::Errors::UnsupportedOptionError) { supervisor.run }

        assert_empty calls[:close]
        assert_empty calls[:global_init]
      end

      it "does not trap signals or report an error" do
        assert_raises(Karafka::Errors::UnsupportedOptionError) { supervisor.run }

        assert_empty calls[:on_sigint]
        assert_empty errors
      end
    end
  end
end
