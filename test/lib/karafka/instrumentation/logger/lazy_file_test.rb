# frozen_string_literal: true

describe_current do
  let(:lazy_file) { described_class.new(&opener) }

  let(:file) { stub.responds_like_instance_of(File) }
  let(:opener_calls) { [] }
  # What the opener resolves to (a file or nil when it cannot be opened)
  let(:opened) { file }
  let(:opener) { -> { opener_calls << true and opened } }
  let(:calls) { Hash.new { |hash, name| hash[name] = [] } }

  before do
    file.stubs(:write).with { |*args| calls[:write] << args }.returns(10)
    file.stubs(:close).with { |*args| calls[:close] << args }
    file.stubs(:flush).with { |*args| calls[:flush] << args }
  end

  describe "#write" do
    it "does not open the underlying file until the first write" do
      lazy_file

      assert_empty opener_calls
    end

    it "opens the file lazily and writes the message" do
      assert_equal 10, lazy_file.write("hello")
      assert_includes calls[:write], ["hello"]
    end

    it "opens the underlying file only once across multiple writes" do
      lazy_file.write("a")
      lazy_file.write("b")

      assert_equal 1, opener_calls.size
      assert_equal 2, calls[:write].size
    end

    context "when the file cannot be opened (opener returns nil)" do
      let(:opened) { nil }

      it "is a no-op and returns nil" do
        assert_nil lazy_file.write("x")
      end

      it "does not retry opening on subsequent writes" do
        lazy_file.write("a")
        lazy_file.write("b")

        assert_equal 1, opener_calls.size
      end
    end

    context "when writing raises a read-only filesystem error" do
      [Errno::EROFS, Errno::EACCES].each do |error|
        context "when it is #{error}" do
          before { file.stubs(:write).raises(error) }

          it "does not raise and returns nil" do
            lazy_file.write("x")

            assert_nil lazy_file.write("x")
          end
        end
      end
    end
  end

  describe "#flush" do
    it "does not open the underlying file just to flush it" do
      assert_nil lazy_file.flush
      assert_empty opener_calls
    end

    it "flushes the underlying file once it was opened" do
      lazy_file.write("a")
      lazy_file.flush

      refute_empty calls[:flush]
    end

    context "when flushing raises a read-only filesystem error" do
      before do
        lazy_file.write("a")
        file.stubs(:flush).raises(Errno::EROFS)
      end

      it "does not raise" do
        lazy_file.flush
      end
    end
  end

  describe "#close" do
    it "does not open the underlying file just to close it" do
      lazy_file.close

      assert_empty opener_calls
      assert_nil lazy_file.close
    end

    it "closes the underlying file once it was opened" do
      lazy_file.write("a")
      lazy_file.close

      refute_empty calls[:close]
    end

    context "when closing raises a read-only filesystem error" do
      before do
        lazy_file.write("a")
        file.stubs(:close).raises(Errno::EROFS)
      end

      it "does not raise" do
        lazy_file.close
      end
    end
  end
end
