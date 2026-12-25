# frozen_string_literal: true

describe_current do
  let(:tracker) { described_class.new }

  let(:topic_name) { "topic" }

  def fetched(partition, offset, topic = topic_name)
    build(:kafka_fetched_message, topic: topic, partition: partition, offset: offset)
  end

  def rewound(*messages)
    messages.each { |message| tracker.track(message) }
    tracker.rewound
  end

  describe "#track and #rewound" do
    context "when nothing was tracked" do
      it { assert_nil tracker.rewound }
    end

    context "when offsets go forward" do
      it { assert_nil rewound(fetched(0, 0), fetched(0, 1), fetched(1, 0), fetched(0, 2)) }
    end

    context "when offsets go back within a run of one partition" do
      it { assert_equal({ topic_name => [0] }, rewound(fetched(0, 5), fetched(0, 0))) }
    end

    context "when offsets go back after a run of another partition" do
      it do
        assert_equal({ topic_name => [0] }, rewound(fetched(0, 5), fetched(1, 1), fetched(0, 0)))
      end
    end

    context "when the same partition of another topic comes in between" do
      it do
        assert_equal(
          { topic_name => [0] },
          rewound(fetched(0, 300), fetched(0, 0, "other"), fetched(0, 1, "other"), fetched(0, 0))
        )
      end
    end

    context "when offsets of one partition go back several times" do
      it do
        assert_equal(
          { topic_name => [0] },
          rewound(fetched(0, 5), fetched(0, 0), fetched(0, 3), fetched(0, 1))
        )
      end
    end

    context "when offsets go back in two partitions of one topic" do
      it do
        assert_equal(
          { topic_name => [0, 1] },
          rewound(fetched(0, 5), fetched(1, 5), fetched(0, 0), fetched(1, 0))
        )
      end
    end

    context "when offsets go back in partitions of several topics" do
      it do
        assert_equal(
          { topic_name => [0], "other" => [0] },
          rewound(fetched(0, 5), fetched(0, 5, "other"), fetched(0, 0), fetched(0, 0, "other"))
        )
      end
    end

    context "when the previous message of the partition was tracked before the last take" do
      before do
        tracker.track(fetched(0, 300))
        tracker.rewound
      end

      it { assert_equal({ topic_name => [0] }, rewound(fetched(0, 0))) }
    end

    context "when rewound partitions were taken" do
      before { rewound(fetched(0, 5), fetched(0, 0)) }

      it { assert_nil tracker.rewound }
    end

    context "when a tracked message changes later" do
      let(:tracked) { fetched(0, 5) }

      before do
        tracker.track(tracked)
        tracked.stubs(:offset).returns(0)
      end

      it "expect to compare with its offset from when it was tracked" do
        assert_equal({ topic_name => [0] }, rewound(fetched(0, 3)))
      end
    end
  end

  describe "#forget" do
    before do
      tracker.track(fetched(0, 300))
      tracker.track(fetched(1, 300))
    end

    context "when a partition was revoked" do
      before { tracker.forget(topic_name => [0]) }

      it "expect not to compare its later messages with offsets from before" do
        assert_nil rewound(fetched(0, 0))
      end

      it "expect to keep the last offsets of other partitions" do
        assert_equal({ topic_name => [1] }, rewound(fetched(0, 5), fetched(1, 0)))
      end
    end

    context "when rewound partitions were not taken yet" do
      before do
        tracker.track(fetched(1, 0))
        tracker.forget(topic_name => [0])
      end

      it { assert_nil tracker.rewound }
    end

    context "when the partition of the previous message was revoked" do
      before { tracker.forget(topic_name => [1]) }

      it { assert_nil rewound(fetched(1, 0)) }
    end

    context "when a partition of another topic was revoked" do
      before { tracker.forget("other" => [0]) }

      it { assert_equal({ topic_name => [0] }, rewound(fetched(0, 0))) }
    end
  end

  describe "#store" do
    before do
      tracker.track(fetched(0, 300))
      tracker.store(fetched(0, 0))
    end

    it "expect not to check the message" do
      assert_nil tracker.rewound
    end

    it "expect to compare later messages with it" do
      assert_equal({ topic_name => [0] }, rewound(fetched(0, 1), fetched(1, 0), fetched(0, 0)))
    end

    context "when a stored message changes later" do
      let(:stored) { fetched(1, 5) }

      before do
        tracker.store(stored)
        stored.stubs(:offset).returns(0)
      end

      it "expect to compare with its offset from when it was stored" do
        assert_equal({ topic_name => [1] }, rewound(fetched(1, 3)))
      end
    end
  end

  describe "#clear" do
    context "when rewound partitions were not taken yet" do
      before do
        tracker.track(fetched(0, 300))
        tracker.track(fetched(0, 0))
        tracker.clear
      end

      it { assert_nil tracker.rewound }
    end

    context "when messages of several partitions were tracked" do
      before do
        tracker.track(fetched(0, 300))
        tracker.track(fetched(1, 300))
        tracker.clear
      end

      it { assert_nil rewound(fetched(0, 0), fetched(1, 0)) }
    end
  end
end
