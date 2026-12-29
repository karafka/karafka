# frozen_string_literal: true

describe_current do
  let(:karafka) { described_class }

  before { karafka.instance_variable_set(:@root, nil) }

  # The memoized root can come from a stubbed env
  after { karafka.instance_variable_set(:@root, nil) }

  describe ".env" do
    it { assert_equal "test", karafka.env }
  end

  describe ".env=" do
    let(:new_env) { rand.to_s }

    before { karafka.env = new_env }

    after { karafka.env = "test" }

    it { assert_equal new_env, karafka.env }
    it { assert_kind_of Karafka::Env, karafka.env }
  end

  describe ".logger" do
    it "expect to use app logger" do
      assert_equal described_class::App.config.logger, karafka.logger
    end
  end

  describe ".monitor" do
    it "expect to use app monitor" do
      assert_equal described_class::App.config.monitor, karafka.monitor
    end
  end

  describe ".gem_root" do
    context "when we want to get gem root path" do
      let(:path) { Dir.pwd }

      it { assert_equal path, karafka.gem_root.to_path }
    end
  end

  describe ".root" do
    context "when we want to get app root path" do
      # Real ENV changes, as Ruby 4.1 does not let Mocha stub ENV
      let(:original_envs) { ENV.to_h.slice("KARAFKA_ROOT_DIR", "BUNDLE_GEMFILE") }
      let(:root_dir_env) { nil }

      before do
        original_envs
        ENV["KARAFKA_ROOT_DIR"] = root_dir_env
        # Tools like ruby-lsp alter it, so it must not decide about the root
        ENV["BUNDLE_GEMFILE"] = "/altered/Gemfile"
      end

      after do
        ENV.delete("KARAFKA_ROOT_DIR")
        ENV.delete("BUNDLE_GEMFILE")
        ENV.update(original_envs)
      end

      it { assert_equal Dir.pwd, karafka.root.to_path }

      context "when KARAFKA_ROOT_DIR is specified" do
        let(:root_dir_env) { "./karafka_dir" }

        it { assert_equal "./karafka_dir", karafka.root.to_path }
      end
    end
  end

  describe ".core_root" do
    context "when we want to get core root path" do
      let(:path) { Pathname.new(File.join(Dir.pwd, "lib", "karafka")) }

      it { assert_equal path, karafka.core_root }
    end
  end

  describe ".boot_file" do
    let(:original_boot_file) { ENV["KARAFKA_BOOT_FILE"] }

    before do
      original_boot_file
      ENV["KARAFKA_BOOT_FILE"] = boot_file
    end

    after { ENV["KARAFKA_BOOT_FILE"] = original_boot_file }

    context "when KARAFKA_BOOT_FILE is not defined" do
      let(:boot_file) { nil }
      let(:default) { File.join(described_class.root, "karafka.rb") }

      it "expect to use default one" do
        assert_equal Pathname.new(default), karafka.boot_file
      end
    end

    context "when KARAFKA_BOOT_FILE is defined as absolute" do
      let(:boot_file) { "/#{rand}" }

      it "expect to use one from env as absolute" do
        assert_equal Pathname.new(boot_file), karafka.boot_file
      end
    end

    context "when KARAFKA_BOOT_FILE is defined as local" do
      let(:boot_file) { rand.to_s }

      it "expect to use one from env as absolute expanded" do
        assert_equal Pathname.new(Karafka.root.join(boot_file)), karafka.boot_file
      end
    end
  end
end
