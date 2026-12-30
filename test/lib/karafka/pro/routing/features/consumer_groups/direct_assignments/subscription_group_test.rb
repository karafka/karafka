# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

describe_current do
  let(:subscription_group) { build(:routing_subscription_group) }

  let(:active_topic) do
    stub_everything(
      active?: true,
      direct_assignments: stub_everything(active?: false).responds_like_instance_of(Karafka::Pro::Routing::Features::ConsumerGroups::DirectAssignments::Config),
      subscription_name: "active_topic"
    ).responds_like_instance_of(Karafka::Routing::Topic)
  end

  let(:inactive_topic) { stub_everything(active?: false).responds_like_instance_of(Karafka::Routing::Topic) }

  let(:direct_assignment_active_topic) do
    stub_everything(
      active?: true,
      direct_assignments: stub_everything(
        active?: true,
        partitions: [1, 2, 3]
      ).responds_like_instance_of(Karafka::Pro::Routing::Features::ConsumerGroups::DirectAssignments::Config),
      subscription_name: "direct_topic"
    ).responds_like_instance_of(Karafka::Routing::Topic)
  end

  let(:topics) { [active_topic, inactive_topic, direct_assignment_active_topic] }

  before { subscription_group.stubs(:topics).returns(topics) }

  describe "#subscriptions" do
    context "when there are active topics without direct assignments" do
      it "returns an array of subscription names" do
        assert_equal ["active_topic"], subscription_group.subscriptions
      end
    end

    context "when all active topics have direct assignments" do
      let(:topics) { [direct_assignment_active_topic] }

      it "returns false indicating no subscriptions" do
        assert_same false, subscription_group.subscriptions
      end
    end
  end

  describe "#assignments" do
    let(:consumer) { stub_everything.responds_like_instance_of(Karafka::Connection::Proxy) }
    let(:iterator_expander) { stub_everything.responds_like_instance_of(Karafka::Pro::Iterator::Expander) }
    let(:tpl_builder) { stub_everything.responds_like_instance_of(Karafka::Pro::Iterator::TplBuilder) }
    let(:topic_partition_list) { stub_everything.responds_like_instance_of(Rdkafka::Consumer::TopicPartitionList) }

    before do
      # Built before the stubs, as they use the stubbed classes
      iterator_expander
      tpl_builder
      Karafka::Pro::Iterator::Expander.stubs(:new).returns(iterator_expander)
      iterator_expander.stubs(:call).returns(topics)
      Karafka::Pro::Iterator::TplBuilder.stubs(:new).returns(tpl_builder)
      tpl_builder.stubs(:call).returns(topic_partition_list)
    end

    context "when there are active topics with direct assignments" do
      it "returns a topic partition list for assignments" do
        assert_equal topic_partition_list, subscription_group.assignments(consumer)
      end
    end

    context "when there are no active topics with direct assignments" do
      let(:topics) { [active_topic, inactive_topic] } # No topics with active direct assignments

      it "returns false indicating no assignments" do
        assert_same false, subscription_group.assignments(consumer)
      end
    end
  end
end
