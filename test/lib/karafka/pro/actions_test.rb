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
  let(:registry) { Karafka::Pro::Actions::Registry.new }
  let(:read_actions) do
    described_class.post_setup(Karafka::App.config)
    registry.to_a
  end

  before { described_class.stubs(:registry).returns(registry) }

  describe ".post_setup" do
    it "expect to register core actions" do
      described_class.post_setup(Karafka::App.config)

      assert_equal %w[cluster lags messages routing topic topics], registry.map(&:action_name)
    end

    it "expect to register the execution event once" do
      2.times { described_class.post_setup(Karafka::App.config) }

      assert_includes Karafka.monitor.notifications_bus.available_events, "action.executed"
    end
  end

  describe "read-only guarantees" do
    let(:forbidden) do
      /(?<!Actions)::Admin\b|\bAdmin(::|\.(?!new\b))|Rdkafka|WaterDrop|[Pp]roducer|Commanding/
    end

    it "expect every core action to be a read action" do
      refute_empty read_actions
      read_actions.each { |action| assert_operator action, :<, Karafka::Pro::Actions::Read }
    end

    it "expect the check to catch direct and relative references" do
      violations = [
        "Karafka::Admin.delete_topic(name)",
        "::Karafka::Admin.delete_topic(name)",
        "Admin::Topics.delete(name)",
        "Admin::Configs.alter(resource)",
        "Admin.delete_topic(name)",
        "admin_class = Karafka::Admin",
        "Pro::Admin::Recovery.read_committed_offsets(id)",
        "::Rdkafka::Config.new({}).admin",
        "Karafka.producer.produce_sync(topic: name)",
        "WaterDrop::Producer.new",
        "Web::Pro::Commanding::Dispatcher.request"
      ]

      violations.each { |violation| assert_match forbidden, violation }
      assert_same false, forbidden.match?("admin.cluster_info")
      assert_same false, forbidden.match?("Admin.new")
      assert_same false, forbidden.match?("Karafka::Pro::Actions::Admin.new")
    end

    it "expect read actions not to reference Karafka::Admin, rdkafka, producers or commanding" do
      read_actions.each do |action|
        source = File
          .readlines(Object.const_source_location(action.name).first)
          .reject { |line| line.strip.start_with?("#") }
          .join

        refute_match forbidden, source, action.name
      end
    end
  end

  describe "arguments schemas" do
    it "expect each action to produce a valid JSON Schema object" do
      read_actions.each do |action|
        schema = action.schema

        assert_equal "object", schema[:type]
        assert_same false, schema[:additionalProperties]
        schema[:properties].each_value do |property|
          assert_includes %w[string integer], property[:type]
          assert_kind_of String, property[:description]
        end

        assert_empty schema[:required] - schema[:properties].keys
        assert_kind_of String, JSON.generate(schema)
      end
    end
  end

  # Agents and scripts depend on the arguments and output shapes, so they are a public API. When
  # these snapshots change, `Result::SCHEMA_VERSION` has to change as well.
  describe "snapshots of the current schema version" do
    let(:arguments_snapshot) do
      {
        "cluster" => [%w[fields], []],
        "lags" => [%w[fields group_id topic_name page per_page], []],
        "messages" => [
          %w[fields topic_name partition start_offset count max_payload_size],
          %w[topic_name partition]
        ],
        "routing" => [%w[fields], []],
        "topic" => [%w[fields topic_name], %w[topic_name]],
        "topics" => [%w[fields pattern page per_page], []]
      }
    end

    let(:output_snapshot) do
      {
        "cluster" => %w[
          cluster_id controller controller.id controller.host controller.port controller.rack
          brokers brokers.id brokers.host brokers.port brokers.rack
        ],
        "lags" => %w[
          group_id consumer_group_state topic_name partition offset_committed lag_committed
          member member.member_id member.client_id member.host
        ],
        "messages" => %w[
          partition offset timestamp key key_encoding key_truncated payload payload_encoding
          payload_size payload_truncated headers_truncated
          headers headers.name headers.name_encoding headers.name_truncated
          headers.value headers.value_encoding headers.value_truncated
        ],
        "routing" => %w[
          group_id group_type subscription_group_id topic_name active consumer
          source_location source_location.path source_location.line
        ],
        "topic" => %w[
          topic_name partition_count
          partitions partitions.partition partitions.leader partitions.replicas
          partitions.in_sync_replicas partitions.low_watermark partitions.high_watermark
          configs configs.name configs.value configs.default configs.read_only configs.sensitive
        ],
        "topics" => %w[topic_name partition_count]
      }
    end

    let(:admin) { stub.responds_like_instance_of(Karafka::Pro::Actions::Admin) }
    let(:broker) { { id: 1, host: "127.0.0.1", port: 9092, rack: nil } }
    let(:member) do
      { member_id: "m", client_id: "c", host: "/127.0.0.1", assignment: { "orders" => [0] } }
    end
    let(:cluster_metadata) do
      Struct.new(:topics).new(
        [
          {
            topic_name: "orders",
            partition_count: 1,
            partitions: [{ partition_id: 0, leader: 1, replicas: [1], isrs: [1] }]
          }
        ]
      )
    end
    let(:topic) { Struct.new(:name, :consumer, :active?).new("orders", Karafka::Pro::BaseConsumer, true) }
    let(:subscription_group) { Struct.new(:id, :topics).new("sg", [topic]) }
    let(:group) do
      Struct.new(:id, :group_type, :subscription_groups, :topics)
        .new("cg", :consumer, [subscription_group], [topic])
    end

    before do
      Karafka::App.stubs(:routes).returns([group])
      Karafka::App.routes.stubs(:consumer_groups).returns([group])
      admin.stubs(
        describe_cluster: { cluster_id: "c", controller: broker, brokers: [broker] },
        cluster_info: cluster_metadata,
        read_watermark_offsets: { "orders" => { 0 => [0, 1] } },
        describe_topic_configs: [Karafka::Admin::Configs::Config.new(name: "a", value: "b")],
        read_lags_with_offsets: { "cg" => { "orders" => { 0 => { offset: 0, lag: 1 } } } },
        list_consumer_groups: [{ group_id: "cg", state: :stable }],
        describe_consumer_groups: [{ group_id: "cg", state: :stable, members: [member] }],
        read_topic: [build(:messages_message, topic: "orders", raw_headers: { "h" => "v" })]
      )
    end

    it "expect the actions arguments to match the snapshot" do
      catalog = read_actions.to_h do |action|
        schema = action.schema

        [action.action_name, [schema[:properties].keys, schema[:required]]]
      end

      assert_equal arguments_snapshot, catalog
    end

    it "expect the declared output fields to match the snapshot" do
      assert_equal output_snapshot, read_actions.to_h { |action| [action.action_name, action.field_names] }
    end

    it "expect the actions to return exactly the fields they declare" do
      read_actions.each do |action|
        args = {
          Karafka::Pro::Actions::Queries::Topic => { topic_name: "orders" },
          Karafka::Pro::Actions::Queries::Messages => { topic_name: "orders", partition: 0 }
        }.fetch(action, {})
        output = action.new(admin: admin).call(**args)
        output = output.rows if output.is_a?(Karafka::Pro::Actions::Base::Output)
        row = [output].flatten.first

        returned = row.flat_map do |name, value|
          nested = [value].flatten.first

          [name.to_s, *(nested.is_a?(Hash) ? nested.keys.map { |key| "#{name}.#{key}" } : [])]
        end

        assert_equal action.field_names.sort, returned.sort, action.action_name
      end
    end

    it "expect the envelope keys to match the snapshot" do
      success = Karafka::Pro::Actions::Result.new(success: true, data: [], meta: {})
      failure = Karafka::Pro::Actions::Result.new(success: false, error: "failed", details: {})

      assert_equal %i[schema_version ok data meta], success.to_h.keys
      assert_equal %i[schema_version ok error details meta], failure.to_h.keys
    end

    it { assert_equal 1, Karafka::Pro::Actions::Result::SCHEMA_VERSION }
  end
end
