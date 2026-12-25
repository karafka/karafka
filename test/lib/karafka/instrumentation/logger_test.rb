# frozen_string_literal: true

describe Karafka::Instrumentation::Logger do
  let(:logger) { described_class.new }

  it { assert_operator described_class, :<, Logger }

  describe "#new" do
    let(:karafka_test_root) { Pathname(Dir::Tmpname.create("karafka") { |_| nil }) }
    let(:log_path) { karafka_test_root.join("log/#{Karafka.env}.log") }

    before { Karafka::App.stubs(:root).returns(karafka_test_root) }

    after { FileUtils.rm_rf(karafka_test_root) }

    it "does not create a log file before the first write" do
      Dir.mkdir(karafka_test_root, 0o700)

      described_class.new

      refute_path_exists log_path
    end

    it "expect to be of a proper level" do
      assert_equal Logger::ERROR, logger.level
    end

    context "when the dir does not exist" do
      context "when parent dir is not writable" do
        before { Dir.mkdir(karafka_test_root, 0o500) }

        it do
          logger.error("message")

          refute_path_exists log_path
        end
      end

      context "when parent dir is writable" do
        before { Dir.mkdir(karafka_test_root, 0o700) }

        it do
          logger.error("message")
          logger.send(:file).flush

          assert_includes log_path.read, "message"
        end
      end
    end

    context "when the dir exists and file does not exists" do
      before { Dir.mkdir(karafka_test_root, 0o700) }

      context "when dir is not writable" do
        before { Dir.mkdir(File.dirname(log_path), 0o500) }

        it do
          logger.error("message")

          refute_path_exists log_path
        end
      end

      context "when dir is writable" do
        before { Dir.mkdir(File.dirname(log_path), 0o700) }

        it do
          logger.error("message")
          logger.send(:file).flush

          assert_includes log_path.read, "message"
        end
      end
    end

    context "when file exists" do
      before { FileUtils.mkdir_p(File.dirname(log_path), mode: 0o700) }

      context "when file is writable" do
        before { FileUtils.install(File::NULL, log_path, mode: 0o700) }

        it do
          logger.error("message")
          logger.send(:file).flush

          assert_includes log_path.read, "message"
        end
      end

      context "when file is not writable" do
        before { FileUtils.install(File::NULL, log_path, mode: 0o400) }

        it do
          size = log_path.size

          logger.error("message")

          assert_equal size, log_path.size
        end
      end
    end
  end

  describe "#flush" do
    let(:karafka_test_root) { Pathname(Dir::Tmpname.create("karafka") { |_| nil }) }
    let(:log_path) { karafka_test_root.join("log/#{Karafka.env}.log") }
    let(:stdout_flushes) { [] }

    before do
      Karafka::App.stubs(:root).returns(karafka_test_root)
      Dir.mkdir(karafka_test_root, 0o700)
      $stdout.stubs(:write)
      $stdout.stubs(:flush).with { |*args| stdout_flushes << args }
    end

    after { FileUtils.rm_rf(karafka_test_root) }

    it "writes buffered logs to the log file" do
      logger.error("message")

      refute_includes log_path.read, "message"

      logger.flush

      assert_includes log_path.read, "message"
    end

    it "flushes stdout" do
      logger.flush

      refute_empty stdout_flushes
    end

    context "when stdout stalls" do
      let(:original_stdout) { $stdout }
      # Mocha stubs cannot run code, so the stalling stdout is a separate object
      let(:stalling_stdout) do
        Class.new do
          def write(*)
            nil
          end

          def flush
            Kernel.sleep(5)
          end
        end.new
      end

      before do
        original_stdout
        $stdout = stalling_stdout
      end

      after { $stdout = original_stdout }

      it "writes buffered logs to the log file before the stdout flush" do
        logger.error("message")

        Thread.new { logger.flush }.join(1)

        assert_includes log_path.read, "message"
      end
    end

    context "when stdout is a buffered pipe without a reader" do
      let(:original_stdout) { $stdout }
      let(:pipe) { IO.pipe }

      before do
        original_stdout
        reader, writer = pipe
        reader.close
        writer.sync = false
        $stdout = writer
      end

      after do
        $stdout = original_stdout
        writer = pipe.last
        writer.close
      rescue Errno::EPIPE
        nil
      end

      it "still writes buffered logs to the log file" do
        logger.error("message")

        logger.flush

        assert_includes log_path.read, "message"
      end
    end
  end

  describe "#file" do
    let(:log_file) { Karafka::App.root.join("log", "#{Karafka.env}.log") }

    it "opens a log_file in append mode" do
      assert_equal log_file.to_s, logger.send(:file).path.to_s
    end
  end

  describe "read-only filesystem handling (EROFS)" do
    let(:karafka_test_root) { Pathname(Dir::Tmpname.create("karafka") { |_| nil }) }
    let(:log_path) { karafka_test_root.join("log/#{Karafka.env}.log") }
    let(:opens) { [] }

    before do
      Karafka::App.stubs(:root).returns(karafka_test_root)
      Dir.mkdir(karafka_test_root, 0o700)
    end

    after { FileUtils.rm_rf(karafka_test_root) }

    context "when opening the log file raises EROFS" do
      before do
        # The log directory "exists" but the filesystem is read-only, so opening fails
        FileUtils.stubs(:mkdir_p)
        File.stubs(:open).with { |*args| opens << args }.raises(Errno::EROFS)
      end

      it "does not raise and does not create the log file" do
        logger.error("message")

        refute_path_exists log_path
      end

      it "attempts to open the file only once across many writes" do
        logger.error("a")
        logger.error("b")
        logger.error("c")

        assert_equal [[log_path, "a"]], opens
      end
    end

    context "when the file turns read-only after being opened (write raises EROFS)" do
      let(:handle) { stub(close: nil).responds_like_instance_of(File) }

      before do
        FileUtils.stubs(:mkdir_p)
        File.stubs(:open).with(log_path, "a").returns(handle)
        handle.stubs(:write).raises(Errno::EROFS)
      end

      it "does not raise" do
        logger.error("message")
      end
    end
  end
end
