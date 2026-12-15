# frozen_string_literal: true

describe_current do
  # App gets dsl, so it is easier to test against it
  let(:app_class) { Karafka::App }

  describe "#config" do
    let(:config) { Karafka::App.config }

    before do
      # Read before stubbing: Karafka::App.config itself goes through Config.config
      config
      Karafka::Setup::Config.expects(:config).at_least_once.returns(config)
    end

    it "aliases to Config" do
      assert_equal config, app_class.config
    end
  end

  describe "#setup" do
    it "delegates it to Config setup and set framework to initializing state" do
      Karafka::Setup::Config.expects(:setup)

      app_class.setup
    end
  end
end
