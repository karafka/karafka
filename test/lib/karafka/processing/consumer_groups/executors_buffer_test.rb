# frozen_string_literal: true

describe_current do
  let(:buffer) { described_class.new(client, subscription_group) }
  let(:client) { stub.responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client) }
  let(:group_id) { SecureRandom.hex(6) }
  let(:coordinator) { build(:processing_coordinator) }
  let(:topic_name) { "topic_name1" }
  let(:partition_id) { 0 }
  let(:parallel_key) { 0 }
  let(:subscription_group) { groups.first.subscription_groups.first }

  let(:fetched_executor) do
    buffer.find_or_create(topic_name, partition_id, parallel_key, coordinator)
  end

  let(:groups) do
    Karafka::Routing::Builder.new.draw do
      consumer_group :group_name1 do
        topic :topic_name1 do
          consumer Class.new(Karafka::BaseConsumer)
        end
      end
    end
  end

  describe "#find_or_create" do
    context "when the executor is not in the buffer" do
      it { assert_equal subscription_group.id, fetched_executor.group_id }

      it "expect to create a new one" do
        assert_kind_of Karafka::Processing::ConsumerGroups::Executor, fetched_executor
      end
    end

    context "when executor is in a buffer" do
      let(:existing_executor) do
        buffer.find_or_create(topic_name, partition_id, parallel_key, coordinator)
      end

      before { existing_executor }

      it { assert_equal subscription_group.id, fetched_executor.group_id }

      it "expect to re-use existing one" do
        assert_equal existing_executor, fetched_executor
      end
    end
  end

  describe "#each" do
    context "when there are no executors" do
      it "expect not to yield anything" do
        yields = []
        buffer.each { |*args| yields << args }

        assert_empty yields
      end
    end

    context "when there are executors" do
      before { fetched_executor }

      it "expect to yield with executor from this topic partition" do
        yields = []
        buffer.each { |*args| yields << args }

        assert_equal [[fetched_executor]], yields
      end
    end
  end

  describe "#find_all" do
    context "when no executors present" do
      it { assert_equal [], buffer.find_all(topic_name, partition_id) }
    end

    context "when executors are present" do
      before { fetched_executor }

      it { assert_equal [fetched_executor], buffer.find_all(topic_name, partition_id) }
    end
  end

  describe "#find_all_or_create" do
    let(:found) { buffer.find_all_or_create(topic_name, partition_id, coordinator) }

    context "when executors are present" do
      before { fetched_executor }

      it { assert_equal [fetched_executor], found }
    end

    context "when no executors were present" do
      let(:fetched_executor) { nil }

      it { assert_equal 1, found.size }

      it "expect to build a new one" do
        assert_kind_of Karafka::Processing::ConsumerGroups::Executor, found.first
      end
    end
  end

  describe "#revoke" do
    before { fetched_executor }

    it "expect to remove all executors from a given topic partition" do
      buffer.revoke(topic_name, partition_id)
      executor = buffer.find_or_create(topic_name, partition_id, parallel_key, coordinator)

      refute_equal fetched_executor, executor
    end
  end

  describe "#clear" do
    let(:pre_cleaned_executor) do
      buffer.find_or_create(topic_name, partition_id, parallel_key, coordinator)
    end

    before do
      pre_cleaned_executor
      buffer.clear
    end

    it "expect to rebuild after clearing as clearing should empty the buffer" do
      refute_equal pre_cleaned_executor, fetched_executor
    end
  end
end
