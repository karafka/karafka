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
  let(:seek_consumer_group_calls) { [] }

  let(:command) { described_class.new(options) }

  let(:options) { {} }

  describe "#call" do
    before do
      Karafka::App.routes.stubs(:select).returns(parallel_routes)
      Karafka::App.routes.stubs(:clear)

      Karafka::Admin.stubs(:read_lags_with_offsets).returns(offsets_data)
      Karafka::Admin.stubs(:seek_consumer_group).with { |*args| seek_consumer_group_calls << args }
    end

    let(:parallel_routes) do
      segment_origin = "test-origin-group"

      [
        stub(
          name: "test-origin-group-parallel-0",
          segment_origin: segment_origin,
          parallel_segments?: true,
          topics: [
            stub(name: "topic1").responds_like_instance_of(Karafka::Routing::Topic),
            stub(name: "topic2").responds_like_instance_of(Karafka::Routing::Topic)
          ]
        ).responds_like_instance_of(Karafka::Routing::ConsumerGroup),
        stub(
          name: "test-origin-group-parallel-1",
          segment_origin: segment_origin,
          parallel_segments?: true,
          topics: [
            stub(name: "topic1").responds_like_instance_of(Karafka::Routing::Topic),
            stub(name: "topic2").responds_like_instance_of(Karafka::Routing::Topic)
          ]
        ).responds_like_instance_of(Karafka::Routing::ConsumerGroup)
      ]
    end

    let(:offsets_data) do
      {
        "test-origin-group" => {
          "topic1" => {
            "0" => { offset: 100, lag: 0 },
            "1" => { offset: 200, lag: 0 }
          },
          "topic2" => {
            "0" => { offset: 300, lag: 0 },
            "1" => { offset: 400, lag: 0 }
          }
        },
        "test-origin-group-parallel-0" => {
          "topic1" => {
            "0" => { offset: 0, lag: 0 },
            "1" => { offset: 0, lag: 0 }
          },
          "topic2" => {
            "0" => { offset: 0, lag: 0 },
            "1" => { offset: 0, lag: 0 }
          }
        },
        "test-origin-group-parallel-1" => {
          "topic1" => {
            "0" => { offset: 0, lag: 0 },
            "1" => { offset: 0, lag: 0 }
          },
          "topic2" => {
            "0" => { offset: 0, lag: 0 },
            "1" => { offset: 0, lag: 0 }
          }
        }
      }
    end

    it "distributes offsets to all segment consumer groups" do
      command.call

      expected = {
        "topic1" => { "0" => 100, "1" => 200 },
        "topic2" => { "0" => 300, "1" => 400 }
      }

      assert_equal(
        [["test-origin-group-parallel-0", expected], ["test-origin-group-parallel-1", expected]],
        seek_consumer_group_calls
      )
    end

    context "when segments already have offsets" do
      let(:offsets_data) do
        {
          "test-origin-group" => {
            "topic1" => {
              "0" => { offset: 100, lag: 0 },
              "1" => { offset: 200, lag: 0 }
            }
          },
          "test-origin-group-parallel-0" => {
            "topic1" => {
              "0" => { offset: 50, lag: 0 },
              "1" => { offset: 0, lag: 0 }
            }
          },
          "test-origin-group-parallel-1" => {
            "topic1" => {
              "0" => { offset: 0, lag: 0 },
              "1" => { offset: 0, lag: 0 }
            }
          }
        }
      end

      context "without force option" do
        it "raises CommandValidationError" do
          assert_raises(Karafka::Errors::CommandValidationError) { command.call }
        end
      end

      context "with force option" do
        let(:options) { { force: true } }

        it "distributes offsets despite existing segment offsets" do
          command.call
          assert_equal 2, seek_consumer_group_calls.size
        end
      end
    end

    context "when reading the offsets fails with a broker error" do
      before do
        Karafka::Admin
          .stubs(:read_lags_with_offsets)
          .raises(Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT))
      end

      it "prints the failure and raises a validation error without applying" do
        assert_output(/details .*failed/) do
          assert_raises(Karafka::Errors::CommandValidationError) { command.call }
        end

        assert_empty seek_consumer_group_calls
      end
    end

    context "when applying the distribution fails with a broker error" do
      before do
        Karafka::Admin
          .stubs(:seek_consumer_group)
          .raises(Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT))
      end

      it "prints the failure and raises a validation error" do
        assert_output(/Adjusting offsets .*failed/) do
          assert_raises(Karafka::Errors::CommandValidationError) { command.call }
        end
      end
    end

    context "when a parallel segments consumer group has active members" do
      before do
        Karafka::Admin
          .stubs(:seek_consumer_group)
          .raises(Karafka::Errors::ConsumerGroupNotEmptyError.new("test-origin-group-parallel-0"))
      end

      it "raises a validation error with a readable failure message" do
        error = assert_raises(Karafka::Errors::CommandValidationError) { command.call }

        assert_match(
          /Consumer group .*test-origin-group-parallel-0.* has active members/,
          error.message
        )
      end
    end
  end
end
