# frozen_string_literal: true

# Forks, so it runs in the separate fork run (see Rakefile)
describe Karafka::Deserializing::Parallel::Pool do
  let(:pool) { described_class.instance }

  let(:deserializer) do
    Class.new do
      def call(message)
        message.raw_payload.upcase
      end
    end.new.freeze
  end
  let(:distributor) { Karafka::Deserializing::Parallel::Distributor.new }
  let(:messages) do
    Array.new(100) do |i|
      stub(raw_payload: "payload_#{i}")
    end
  end

  before { pool.reset! }

  after { pool.reset! }

  if RUBY_VERSION >= "4.0"
    context "when dispatching from a process forked after the pool was started" do
      before { pool.start(2, min_payloads: 50) }

      it "deserializes with workers of the forked process" do
        reader, writer = IO.pipe

        pid = fork do
          reader.close
          retrieving = Thread.new do
            pool.dispatch_async(messages, deserializer, distributor).retrieve
          end
          exit!(1) unless retrieving.join(5)

          writer.write(retrieving.value.first)
          writer.close
          exit!(0)
        end

        writer.close
        Process.wait(pid)

        assert_equal 0, $CHILD_STATUS.exitstatus
        assert_equal "PAYLOAD_0", reader.read
      end
    end
  end
end
