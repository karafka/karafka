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
  subject(:decorated) { decorator.call(statistics) }

  let(:decorator) { described_class.new }
  let(:client_name) { SecureRandom.hex(6) }
  let(:registry) { Karafka::Pro::Instrumentation::ConsumerGroups::LagCompensation::Registry.instance }

  let(:statistics) do
    {
      "name" => client_name,
      "topics" => {
        "topic" => {
          "partitions" => {
            "0" => {
              "hi_offset" => 10,
              "ls_offset" => 10,
              "committed_offset" => 5,
              "stored_offset" => 5,
              "consumer_lag" => 5,
              "consumer_lag_stored" => 5
            }
          }
        }
      }
    }
  end

  after { registry.evict(client_name) }

  context "when there is no refreshed data" do
    it "acts as the standard decorator" do
      expect(decorated["topics"]["topic"]["partitions"]["0"]["consumer_lag"]).to eq(5)
    end
  end

  context "when there is refreshed data" do
    before do
      registry.update(
        client_name,
        { "topic" => { 0 => 95 } }
      )
    end

    it "applies the lag compensation prior to the standard decoration" do
      partition = decorated["topics"]["topic"]["partitions"]["0"]

      expect(partition["ls_offset"]).to eq(95)
      expect(partition["consumer_lag"]).to eq(90)
    end
  end

  context "when the statistics have a librdkafka-like partitions structure" do
    let(:partitions) { decorated["topics"]["topic"]["partitions"] }

    let(:statistics) do
      {
        "name" => client_name,
        "topics" => {
          "topic" => {
            "partitions" => {
              "-1" => { "age" => 100 },
              "0" => { "fetch_state" => "active", "consumer_lag" => 50 },
              "1" => { "fetch_state" => "none", "consumer_lag" => 30 },
              "2" => { "fetch_state" => "stopped", "consumer_lag" => 10 }
            }
          }
        }
      }
    end

    let(:statistics2) do
      {
        "name" => client_name,
        "topics" => {
          "topic" => {
            "partitions" => {
              "-1" => { "age" => 200 },
              "0" => { "fetch_state" => "active", "consumer_lag" => 40 },
              "1" => { "fetch_state" => "none", "consumer_lag" => 25 },
              "2" => { "fetch_state" => "stopped", "consumer_lag" => 5 }
            }
          }
        }
      }
    end

    subject(:decorated) do
      decorator.call(statistics)
      decorator.call(statistics2)
    end

    context "when fetched_partitions_only is off" do
      it "expect to decorate every partition" do
        expect(partitions["-1"]["age_d"]).to eq(100)
        expect(partitions["0"]["consumer_lag_d"]).to eq(-10)
        expect(partitions["1"]["consumer_lag_d"]).to eq(-5)
        expect(partitions["2"]["consumer_lag_d"]).to eq(-5)
      end
    end

    context "when fetched_partitions_only is on" do
      let(:original_fetched_partitions_only) do
        Karafka::App.config.internal.statistics.consumer_groups.fetched_partitions_only
      end

      before do
        original_fetched_partitions_only
        Karafka::App.config.internal.statistics.consumer_groups.fetched_partitions_only = true
      end

      after do
        Karafka::App.config.internal.statistics.consumer_groups.fetched_partitions_only =
          original_fetched_partitions_only
      end

      it "expect not to decorate the -1 partition" do
        expect(partitions["-1"]).not_to have_key("age_d")
        expect(partitions["-1"]).not_to have_key("age_fd")
      end

      it "expect not to decorate partitions with fetch_state none or stopped" do
        expect(partitions["1"]).not_to have_key("consumer_lag_d")
        expect(partitions["1"]).not_to have_key("consumer_lag_fd")
        expect(partitions["2"]).not_to have_key("consumer_lag_d")
        expect(partitions["2"]).not_to have_key("consumer_lag_fd")
      end

      it "expect to keep the raw values of the skipped partitions" do
        expect(partitions["-1"]["age"]).to eq(200)
        expect(partitions["1"]["consumer_lag"]).to eq(25)
      end

      it "expect to decorate the partition with fetch_state active" do
        expect(partitions["0"]["consumer_lag_d"]).to eq(-10)
        expect(partitions["0"]["consumer_lag_fd"]).to eq(0)
      end

      context "when the partitions hash contains a non-Hash value" do
        let(:statistics) do
          {
            "name" => client_name,
            "topics" => {
              "topic" => {
                "partitions" => { "0" => 5, "1" => { "fetch_state" => "active", "a" => 1 } }
              }
            }
          }
        end

        let(:statistics2) do
          {
            "name" => client_name,
            "topics" => {
              "topic" => {
                "partitions" => { "0" => 7, "1" => { "fetch_state" => "active", "a" => 2 } }
              }
            }
          }
        end

        it "expect not to raise and to skip it (real librdkafka partitions are always Hashes)" do
          expect { decorated }.not_to raise_error
          expect(partitions["0"]).to eq(7)
          expect(partitions).not_to have_key("0_d")
          expect(partitions["1"]["a_d"]).to eq(1)
        end
      end

      context "when a skipped partition becomes fetched again" do
        let(:statistics3) do
          {
            "name" => client_name,
            "topics" => {
              "topic" => {
                "partitions" => {
                  "-1" => { "age" => 300 },
                  "0" => { "fetch_state" => "active", "consumer_lag" => 40 },
                  "1" => { "fetch_state" => "active", "consumer_lag" => 20 }
                }
              }
            }
          }
        end

        subject(:decorated) do
          decorator.call(statistics)
          decorator.call(statistics2)
          decorator.call(statistics3)
        end

        it "expect to compute its delta against the raw previous value" do
          expect(partitions["1"]["consumer_lag_d"]).to eq(-5)
        end
      end

      context "when the lag compensation has refreshed data for the active partition" do
        let(:statistics) do
          {
            "name" => client_name,
            "topics" => {
              "topic" => {
                "partitions" => {
                  "0" => {
                    "fetch_state" => "active",
                    "hi_offset" => 10,
                    "ls_offset" => 10,
                    "committed_offset" => 5,
                    "stored_offset" => 5,
                    "consumer_lag" => 5,
                    "consumer_lag_stored" => 5
                  }
                }
              }
            }
          }
        end

        subject(:decorated) { decorator.call(statistics) }

        before do
          registry.update(
            client_name,
            { "topic" => { 0 => 95 } }
          )
        end

        it "expect to compensate and decorate the active partition" do
          partition = decorated["topics"]["topic"]["partitions"]["0"]

          expect(partition["ls_offset"]).to eq(95)
          expect(partition["consumer_lag"]).to eq(90)
          expect(partition["consumer_lag_d"]).to eq(0)
        end
      end
    end
  end
end
