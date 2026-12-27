# frozen_string_literal: true

describe_current do
  let(:tracker) { described_class.instance }
  let(:group_id) { group.id }
  let(:statistics_name) { "stat_name" }
  let(:partition) { 5 }
  let(:group) { build(:routing_consumer_group) }
  let(:topic) { build(:routing_topic, name: "topic_name", group: group) }
  let(:statistics) do
    {
      "name" => statistics_name,
      "topics" => {
        "topic_name" => {
          "partitions" => {
            "5" => {
              "some_key" => "some_value",
              "fetch_state" => "active"
            }
          }
        }
      }
    }
  end

  describe "#find" do
    let(:result) { tracker.find(topic, partition) }

    context "when statistics exist" do
      before { tracker.add(group_id, statistics) }

      it "returns the statistics for the given topic and partition" do
        assert_equal({ "some_key" => "some_value", "fetch_state" => "active" }, result)
      end
    end

    context "when statistics exist but for not active partition" do
      before do
        statistics["topics"]["topic_name"]["partitions"]["5"]["fetch_state"] = "none"
        tracker.add(group_id, statistics)
      end

      it "returns nothing" do
        assert_equal({}, result)
      end
    end

    context "when statistics do not exist" do
      it "returns an empty hash" do
        assert_equal({}, result)
      end
    end
  end

  describe "#add" do
    let(:result) { tracker.add(group_id, statistics) }

    it "adds the statistics to the tracker" do
      assert_equal({}, tracker.find(topic, partition))

      result

      refute_equal({}, tracker.find(topic, partition))
    end

    context "when tracked statistics expire" do
      let(:next_statistics) do
        {
          "topics" => {
            "topic_name" => {
              "partitions" => { "6" => { "some_key" => "other_value", "fetch_state" => "active" } }
            }
          }
        }
      end

      before do
        tracker.stubs(:monotonic_now).returns(0)
        tracker.add(group_id, statistics)
        tracker.stubs(:monotonic_now).returns(5 * 60 * 1_000 + 1)
        tracker.add(group_id, next_statistics)
      end

      it "evicts them on the next add" do
        assert_equal({}, tracker.find(topic, partition))
      end

      it "keeps the statistics from the next add" do
        assert_equal(
          { "some_key" => "other_value", "fetch_state" => "active" },
          tracker.find(topic, 6)
        )
      end
    end

    context "when find runs while statistics are being added" do
      let(:next_details) { { "some_key" => "next_value", "fetch_state" => "active" } }
      let(:other_details) { { "fetch_state" => "active" } }
      let(:next_statistics) do
        {
          "topics" => {
            "topic_name" => {
              "partitions" => { "5" => next_details, "6" => other_details }
            }
          }
        }
      end
      let(:found_during_add) { [] }

      before do
        tracker.add(group_id, statistics)

        original_fetch = other_details.method(:fetch)
        found = found_during_add
        tracked_tracker = tracker
        tracked_topic = topic
        tracked_partition = partition

        other_details.define_singleton_method(:fetch) do |*args|
          found << tracked_tracker.find(tracked_topic, tracked_partition)
          original_fetch.call(*args)
        end
      end

      it "reads the previous complete snapshot" do
        tracker.add(group_id, next_statistics)

        assert_equal(
          [{ "some_key" => "some_value", "fetch_state" => "active" }],
          found_during_add
        )
      end

      it "reads the new snapshot once the add is done" do
        tracker.add(group_id, next_statistics)

        assert_equal next_details, tracker.find(topic, partition)
      end
    end
  end

  describe ".exists?" do
    let(:result) { described_class.exists?(topic, partition) }

    context "when statistics exist" do
      before { tracker.add(group_id, statistics) }

      it { assert_same true, result }
    end

    context "when statistics do not exist" do
      before { tracker.clear }

      it { assert_same false, result }
    end
  end

  describe "#clear" do
    before { tracker.add(group_id, statistics) }

    it "removes all the statistics" do
      refute_equal({}, tracker.find(topic, partition))

      tracker.clear

      assert_equal({}, tracker.find(topic, partition))
    end
  end
end
