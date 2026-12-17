# frozen_string_literal: true

describe_current do
  let(:client) { described_class.new(500) }

  describe "#wait and #signal" do
    context "when there was a signal" do
      before { client.signal }

      it "expect not to wait for 500ms" do
        before = Time.now.to_f
        client.wait
        after = Time.now.to_f

        assert_operator after - before, :<, 0.5
      end
    end

    context "when there was no signal" do
      it "expect to wait for 500ms" do
        before = Time.now.to_f
        client.wait
        after = Time.now.to_f

        assert_operator after - before, :>=, 0.5
      end
    end
  end
end
