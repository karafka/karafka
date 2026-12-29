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

RSpec.describe_current do
  subject(:command) { described_class.new(options) }

  let(:options) { {} }
  let(:segment_origin) { "test-origin-group" }

  let(:parallel_routes) do
    [
      instance_double(
        Karafka::Routing::ConsumerGroup,
        name: "test-origin-group-parallel-0",
        segment_origin: segment_origin,
        parallel_segments?: true,
        topics: [
          instance_double(Karafka::Routing::Topic, name: "topic1"),
          instance_double(Karafka::Routing::Topic, name: "topic2")
        ]
      ),
      instance_double(
        Karafka::Routing::ConsumerGroup,
        name: "test-origin-group-parallel-1",
        segment_origin: segment_origin,
        parallel_segments?: true,
        topics: [
          instance_double(Karafka::Routing::Topic, name: "topic1"),
          instance_double(Karafka::Routing::Topic, name: "topic2")
        ]
      )
    ]
  end

  describe "#call" do
    before do
      allow(Karafka::App.routes).to receive(:select).and_return(parallel_routes)
      allow(Karafka::App.routes).to receive(:clear)

      allow(Karafka::Admin).to receive(:read_lags_with_offsets) do
        if use_misaligned_offsets
          {
            "test-origin-group" => {
              "topic1" => {
                "0" => { offset: 0, lag: 0 },
                "1" => { offset: 0, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 0, lag: 0 },
                "1" => { offset: 0, lag: 0 }
              }
            },
            "test-origin-group-parallel-0" => {
              "topic1" => {
                "0" => { offset: 100, lag: 0 },
                "1" => { offset: 200, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 100, lag: 0 },
                "1" => { offset: 200, lag: 0 }
              }
            },
            "test-origin-group-parallel-1" => {
              "topic1" => {
                "0" => { offset: 90, lag: 0 },
                "1" => { offset: 210, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 110, lag: 0 },
                "1" => { offset: 190, lag: 0 }
              }
            }
          }
        else
          {
            "test-origin-group" => {
              "topic1" => {
                "0" => { offset: 0, lag: 0 },
                "1" => { offset: 0, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 0, lag: 0 },
                "1" => { offset: 0, lag: 0 }
              }
            },
            "test-origin-group-parallel-0" => {
              "topic1" => {
                "0" => { offset: 100, lag: 0 },
                "1" => { offset: 200, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 100, lag: 0 },
                "1" => { offset: 200, lag: 0 }
              }
            },
            "test-origin-group-parallel-1" => {
              "topic1" => {
                "0" => { offset: 100, lag: 0 },
                "1" => { offset: 200, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 100, lag: 0 },
                "1" => { offset: 200, lag: 0 }
              }
            }
          }
        end
      end

      allow(Karafka::Admin).to receive(:seek_consumer_group)
    end

    let(:use_misaligned_offsets) { false }

    context "when applicable groups exist with aligned offsets" do
      it "collapses offsets to the segment origin consumer group" do
        command.call

        expect(Karafka::Admin)
          .to have_received(:seek_consumer_group)
          .with(
            segment_origin,
            hash_including(
              "topic1" => { "0" => 100, "1" => 200 },
              "topic2" => { "0" => 100, "1" => 200 }
            )
          )
      end
    end

    context "when no applicable groups are found" do
      before do
        allow(Karafka::App.routes).to receive(:select).and_return([])
        allow(Karafka::App.routes).to receive(:clear)
      end

      it "completes without seeking any consumer groups" do
        command.call
        expect(Karafka::Admin).not_to have_received(:seek_consumer_group)
      end
    end

    context "when segments have misaligned offsets" do
      let(:use_misaligned_offsets) { true }

      context "without force option" do
        it "raises CommandValidationError" do
          expect { command.call }.to raise_error(Karafka::Errors::CommandValidationError)
        end
      end

      context "with force option" do
        let(:options) { { force: true } }

        it "collapses to the lowest offsets for each partition" do
          command.call

          expect(Karafka::Admin)
            .to have_received(:seek_consumer_group)
            .with(
              segment_origin,
              hash_including(
                "topic1" => { "0" => 90, "1" => 200 },
                "topic2" => { "0" => 100, "1" => 190 }
              )
            )
        end
      end
    end

    context "when some segments have no committed offset" do
      before do
        allow(Karafka::Admin).to receive(:read_lags_with_offsets).and_return(
          {
            "test-origin-group" => {
              "topic1" => {
                "0" => { offset: 3, lag: 0 },
                "1" => { offset: 3, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 3, lag: 0 },
                "1" => { offset: 3, lag: 0 }
              }
            },
            "test-origin-group-parallel-0" => {
              "topic1" => {
                "0" => { offset: 15, lag: 0 },
                "1" => { offset: 0, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 100, lag: 0 },
                "1" => { offset: -1, lag: 0 }
              }
            },
            "test-origin-group-parallel-1" => {
              "topic1" => {
                "0" => { offset: -1, lag: 0 },
                "1" => { offset: 50, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: -1, lag: 0 },
                "1" => { offset: 200, lag: 0 }
              }
            }
          }
        )
      end

      context "without force option" do
        it "raises CommandValidationError because offsets are inconclusive" do
          expect { command.call }.to raise_error(Karafka::Errors::CommandValidationError)
        end
      end

      context "with force option" do
        let(:options) { { force: true } }

        it "collapses to the lowest existing offset, ignoring segments without one" do
          command.call

          expect(Karafka::Admin)
            .to have_received(:seek_consumer_group)
            .with(
              segment_origin,
              hash_including(
                "topic1" => { "0" => 15, "1" => 0 },
                "topic2" => { "0" => 100, "1" => 200 }
              )
            )
        end
      end
    end

    context "when all segments have no committed offset" do
      before do
        allow(Karafka::Admin).to receive(:read_lags_with_offsets).and_return(
          {
            "test-origin-group" => {
              "topic1" => {
                "0" => { offset: 5, lag: 0 },
                "1" => { offset: 5, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: 5, lag: 0 },
                "1" => { offset: 5, lag: 0 }
              }
            },
            "test-origin-group-parallel-0" => {
              "topic1" => {
                "0" => { offset: -1, lag: 0 },
                "1" => { offset: -1, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: -1, lag: 0 },
                "1" => { offset: -1, lag: 0 }
              }
            },
            "test-origin-group-parallel-1" => {
              "topic1" => {
                "0" => { offset: -1, lag: 0 },
                "1" => { offset: -1, lag: 0 }
              },
              "topic2" => {
                "0" => { offset: -1, lag: 0 },
                "1" => { offset: -1, lag: 0 }
              }
            }
          }
        )
      end

      context "with force option" do
        let(:options) { { force: true } }

        it "writes no offsets because no segment has a committed offset" do
          command.call

          expect(Karafka::Admin)
            .to have_received(:seek_consumer_group)
            .with(segment_origin, {})
        end
      end
    end

    context "when reading the offsets fails with a broker error" do
      before do
        allow(Karafka::Admin)
          .to receive(:read_lags_with_offsets)
          .and_raise(Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT))
      end

      it "prints the failure and raises a validation error without applying" do
        expect { command.call }
          .to raise_error(Karafka::Errors::CommandValidationError)
          .and output(/details .*failed/).to_stdout

        expect(Karafka::Admin).not_to have_received(:seek_consumer_group)
      end
    end

    context "when applying the collapse fails with a broker error" do
      before do
        allow(Karafka::Admin)
          .to receive(:seek_consumer_group)
          .and_raise(Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT))
      end

      it "prints the failure and raises a validation error" do
        expect { command.call }
          .to raise_error(Karafka::Errors::CommandValidationError)
          .and output(/Adjusting offsets .*failed/).to_stdout
      end
    end

    context "when the segment origin consumer group has active members" do
      before do
        allow(Karafka::Admin).to receive(:seek_consumer_group)
          .and_raise(Karafka::Errors::ConsumerGroupNotEmptyError.new(segment_origin))
      end

      it "raises a validation error with a readable failure message" do
        expect { command.call }
          .to raise_error(
            Karafka::Errors::CommandValidationError,
            /Consumer group .*#{segment_origin}.* has active members/
          )
      end
    end
  end

  describe "integration with Admin API" do
    before do
      allow(Karafka::App.routes).to receive(:select).and_return(parallel_routes)
      allow(Karafka::App.routes).to receive(:clear)

      allow(Karafka::Admin).to receive(:read_lags_with_offsets).and_return(
        {
          "test-origin-group" => {
            "topic1" => {
              "0" => { offset: 0, lag: 0 },
              "1" => { offset: 0, lag: 0 }
            },
            "topic2" => {
              "0" => { offset: 0, lag: 0 },
              "1" => { offset: 0, lag: 0 }
            }
          },
          "test-origin-group-parallel-0" => {
            "topic1" => {
              "0" => { offset: 100, lag: 0 },
              "1" => { offset: 200, lag: 0 }
            },
            "topic2" => {
              "0" => { offset: 100, lag: 0 },
              "1" => { offset: 200, lag: 0 }
            }
          },
          "test-origin-group-parallel-1" => {
            "topic1" => {
              "0" => { offset: 100, lag: 0 },
              "1" => { offset: 200, lag: 0 }
            },
            "topic2" => {
              "0" => { offset: 100, lag: 0 },
              "1" => { offset: 200, lag: 0 }
            }
          }
        }
      )

      allow(Karafka::Admin).to receive(:seek_consumer_group)
    end

    it "uses Admin API to seek consumer group with appropriate offsets" do
      command.call

      expect(Karafka::Admin).to have_received(:seek_consumer_group).with(
        segment_origin,
        hash_including(
          "topic1" => { "0" => 100, "1" => 200 },
          "topic2" => { "0" => 100, "1" => 200 }
        )
      )
    end
  end
end
