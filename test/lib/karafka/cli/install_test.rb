# frozen_string_literal: true

describe_current do
  let(:install_cli) { described_class.new }

  it { assert_operator described_class, :<, Karafka::Cli::Base }

  describe "#call" do
    before do
      described_class::INSTALL_DIRS.each do |dir|
        FileUtils
          .stubs(:mkdir_p)
          .with(Karafka.root.join(dir))
      end

      described_class::INSTALL_FILES_MAP.each_value do |target|
        FileUtils
          .stubs(:mkdir_p)
          .with(File.dirname(Karafka.root.join(target)))

        Bundler
          .stubs(:read_file)
          .returns("")

        File
          .stubs(:write)
          .with(Karafka.root.join(target), anything)
      end
    end

    it "expect to create proper dirs and copy template files" do
      install_cli.call
    end

    context "when the share_groups flag is not set (default)" do
      it "expect not to create the ApplicationShareConsumer file" do
        share_target = described_class::SHARE_GROUPS_FILES_MAP.values.first

        File
          .expects(:write)
          .with(Karafka.root.join(share_target), anything)
          .never

        install_cli.call
      end
    end

    context "when the share_groups flag is set" do
      let(:install_cli) do
        cli = described_class.new
        cli.stubs(:options).returns(share_groups: true)
        cli
      end

      before do
        described_class::SHARE_GROUPS_FILES_MAP.each_value do |target|
          FileUtils
            .stubs(:mkdir_p)
            .with(File.dirname(Karafka.root.join(target)))

          File
            .stubs(:write)
            .with(Karafka.root.join(target), anything)
        end
      end

      it "expect to also create the ApplicationShareConsumer file" do
        share_target = described_class::SHARE_GROUPS_FILES_MAP.values.first

        File
          .expects(:write)
          .with(Karafka.root.join(share_target), anything)

        install_cli.call
      end
    end
  end

  describe "#rails?" do
    let(:is_rails) { described_class.new.rails? }

    before { Bundler.stubs(:read_file).returns(gemfile) }

    context "when rails is not in the gemfile" do
      let(:gemfile) { "" }

      it { assert_same false, is_rails }
    end

    context "when rails is in the gemfile" do
      let(:gemfile) { "DEPENDENCIES\n  rails" }

      it { assert_same true, is_rails }
    end
  end

  describe "#names" do
    it { assert_equal %w[install], install_cli.class.names }
  end
end
