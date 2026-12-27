# frozen_string_literal: true

require "net/http"
require "karafka/instrumentation/vendors/kubernetes/base_listener"

# This is fully covered in the integration suite
describe_current do
  let(:listener) { described_class.new }

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end

  describe "#healthy?" do
    it { assert_raises(NotImplementedError) { listener.healthy? } }
  end

  describe "HTTP server" do
    let(:listener) do
      listener_class.new(hostname: "127.0.0.1", port: port, client_read_timeout: 1_000)
    end

    let(:port) { 9_031 }
    let(:listener_class) do
      Class.new(described_class) do
        def healthy?
          true
        end

        def on_app_running(_event)
          start
        end

        def on_app_stopped(_event)
          stop
        end
      end
    end

    let(:probe) do
      lambda do
        client = Net::HTTP.new("127.0.0.1", port)
        client.open_timeout = 3
        client.read_timeout = 3
        client.request(Net::HTTP::Get.new("/")).code
      end
    end

    before { listener.on_app_running(nil) }

    after { listener.on_app_stopped(nil) }

    it { assert_equal "200", probe.call }

    context "when an idle client is connected" do
      let(:idle) { TCPSocket.new("127.0.0.1", port) }

      after { idle.close }

      it "still responds to the next probe" do
        idle
        assert_equal "200", probe.call
      end

      it "closes the idle connection after the client read timeout" do
        assert_nil idle.wait_readable(0.5)
        assert_equal idle, idle.wait_readable(3)
        assert_equal "", idle.read
      end

      context "when the client read timeout is not set" do
        let(:listener) { listener_class.new(hostname: "127.0.0.1", port: port) }

        it "closes the idle connection after the default client read timeout" do
          assert_nil idle.wait_readable(4)
          assert_equal idle, idle.wait_readable(3)
        end
      end
    end

    context "when a client sends a too long request line" do
      let(:client) { TCPSocket.new("127.0.0.1", port) }

      let(:response) do
        client.write("GET /#{"a" * 10_000} HTTP/1.1\r\n\r\n")
        # Closed well before the read timeout, so the size cap and not the deadline closed it
        next :not_closed unless client.wait_readable(0.5)

        client.read
      rescue Errno::ECONNRESET, Errno::EPIPE
        ""
      end

      after { client.close }

      it "closes the connection without a response and keeps serving" do
        assert_equal "", response
        assert_equal "200", probe.call
      end
    end

    context "when a client disconnects before sending anything" do
      it "keeps serving" do
        TCPSocket.new("127.0.0.1", port).close
        assert_equal "200", probe.call
      end
    end
  end
end
