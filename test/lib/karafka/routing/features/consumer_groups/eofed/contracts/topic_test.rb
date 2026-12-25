# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      eofed: {
        active: true
      },
      kafka: {
        "enable.partition.eof": true
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when active flag is not boolean" do
    before { config[:eofed][:active] = rand }

    it { refute_predicate check, :success? }
  end

  context "when eofed is enabled without enable.partition.eof" do
    let(:config) do
      {
        eofed: {
          active: true
        },
        kafka: {
          "enable.partition.eof": false
        }
      }
    end

    it { refute_predicate check, :success? }
  end
end
