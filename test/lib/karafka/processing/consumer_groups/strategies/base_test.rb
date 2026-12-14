# frozen_string_literal: true

describe_current do
  let(:runner) do
    mod = described_class

    klass = Class.new do
      include mod
    end

    klass.new
  end

  describe "#handle_before_schedule_consume" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_consume } }
  end

  describe "#handle_before_consume" do
    it { assert_raises(NotImplementedError) { runner.handle_before_consume } }
  end

  describe "#handle_after_consume" do
    it { assert_raises(NotImplementedError) { runner.handle_after_consume } }
  end

  describe "#handle_before_schedule_revoked" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_revoked } }
  end

  describe "#handle_revoked" do
    it { assert_raises(NotImplementedError) { runner.handle_revoked } }
  end

  describe "#handle_before_schedule_shutdown" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_shutdown } }
  end

  describe "#handle_shutdown" do
    it { assert_raises(NotImplementedError) { runner.handle_shutdown } }
  end

  describe "#handle_before_schedule_idle" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_idle } }
  end

  describe "#handle_idle" do
    it { assert_raises(NotImplementedError) { runner.handle_idle } }
  end
end
