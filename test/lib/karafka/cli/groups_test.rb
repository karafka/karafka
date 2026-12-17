# frozen_string_literal: true

describe_current do
  let(:groups_cli) { described_class.new }
  let(:command) { stub(call: changes) }
  let(:changes) { false }
  let(:options) { {} }

  before do
    groups_cli.stubs(:options).returns(options)
    groups_cli.stubs(:puts)
  end

  describe "#call" do
    {
      "plan" => Karafka::Cli::Groups::Plan,
      "align" => Karafka::Cli::Groups::Align,
      "help" => Karafka::Cli::Groups::Help
    }.each do |action, command_class|
      context "when the action is #{action}" do
        it "runs #{command_class}" do
          command_class.expects(:new).with(delete_undeclared: false).returns(command)

          groups_cli.call(action)
        end
      end
    end

    it "runs help by default" do
      Karafka::Cli::Groups::Help.expects(:new).returns(command)

      groups_cli.call
    end

    context "when deleting undeclared configs is requested" do
      let(:options) { { delete_undeclared: true } }

      it "passes it to the command" do
        Karafka::Cli::Groups::Align.expects(:new).with(delete_undeclared: true).returns(command)

        groups_cli.call("align")
      end
    end

    context "when the action is unknown" do
      it "raises" do
        error = assert_raises(Karafka::Errors::UnrecognizedCommandError) do
          groups_cli.call("migrate")
        end

        assert_equal "Unrecognized groups action: migrate", error.message
      end
    end

    context "when the command fails" do
      before { Karafka::Cli::Groups::Plan.stubs(:new).returns(command) }

      it "exits with 1" do
        command.stubs(:call).raises(Karafka::Errors::CommandValidationError)
        groups_cli.expects(:exit).with(1)

        groups_cli.call("plan")
      end
    end

    context "when detailed exit code is requested" do
      let(:options) { { detailed_exitcode: true } }

      before { Karafka::Cli::Groups::Plan.stubs(:new).returns(command) }

      context "when there are changes" do
        let(:changes) { true }

        it "exits with 2" do
          groups_cli.expects(:exit).with(2)

          groups_cli.call("plan")
        end
      end

      context "when there are no changes" do
        it "exits with 0" do
          groups_cli.expects(:exit).with(0)

          groups_cli.call("plan")
        end
      end
    end

    context "when detailed exit code is not requested" do
      let(:changes) { true }

      before { Karafka::Cli::Groups::Plan.stubs(:new).returns(command) }

      it "does not exit" do
        groups_cli.expects(:exit).never

        groups_cli.call("plan")
      end
    end
  end
end
