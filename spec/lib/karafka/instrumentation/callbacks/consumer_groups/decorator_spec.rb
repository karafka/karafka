# frozen_string_literal: true

RSpec.describe_current do
  subject(:decorator) { described_class.new }

  it { expect(described_class).to be < Karafka::Core::Monitoring::StatisticsDecorator }

  describe "#call" do
    let(:statistics) { { "msg_count" => 1 } }

    it "decorates exactly like the base StatisticsDecorator" do
      expect(decorator.call(statistics)).to eq(
        "msg_count" => 1,
        "msg_count_fd" => 0,
        "msg_count_d" => 0
      )
    end

    context "when stats have a librdkafka-like partitions structure" do
      let(:partitions) { decorated["topics"]["topic"]["partitions"] }

      let(:stats1) do
        {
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

      let(:stats2) do
        {
          "topics" => {
            "topic" => {
              "partitions" => {
                "-1" => { "age" => 200 },
                # A paused partition reports `fetch_state` `active`, so it must stay decorated
                "0" => { "fetch_state" => "active", "consumer_lag" => 40 },
                "1" => { "fetch_state" => "none", "consumer_lag" => 25 },
                "2" => { "fetch_state" => "stopped", "consumer_lag" => 5 }
              }
            }
          }
        }
      end

      subject(:decorated) do
        decorator.call(stats1)
        decorator.call(stats2)
      end

      context "when skip_unfetched_partitions is off" do
        it "expect to decorate every partition" do
          expect(partitions["-1"]["age_d"]).to eq(100)
          expect(partitions["0"]["consumer_lag_d"]).to eq(-10)
          expect(partitions["1"]["consumer_lag_d"]).to eq(-5)
          expect(partitions["2"]["consumer_lag_d"]).to eq(-5)
        end
      end

      context "when skip_unfetched_partitions is on" do
        let(:original_skip) do
          Karafka::App.config.internal.statistics.consumer_groups.skip_unfetched_partitions
        end

        before do
          original_skip
          Karafka::App.config.internal.statistics.consumer_groups.skip_unfetched_partitions = true
        end

        after do
          Karafka::App.config.internal.statistics.consumer_groups.skip_unfetched_partitions =
            original_skip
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

        it "expect to decorate the fetched partitions, including paused ones reporting active" do
          expect(partitions["0"]["consumer_lag_d"]).to eq(-10)
          expect(partitions["0"]["consumer_lag_fd"]).to eq(0)
        end

        context "when the partitions hash contains a non-Hash value" do
          let(:stats1) do
            {
              "topics" => {
                "topic" => {
                  "partitions" => { "0" => 5, "1" => { "fetch_state" => "active", "a" => 1 } }
                }
              }
            }
          end

          let(:stats2) do
            {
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
            # unlike the base, skip mode does not decorate a numeric partitions entry
            expect(partitions).not_to have_key("0_d")
            expect(partitions["1"]["a_d"]).to eq(1)
          end
        end

        context "when a skipped partition becomes fetched again" do
          let(:stats3) do
            {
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
            decorator.call(stats1)
            decorator.call(stats2)
            decorator.call(stats3)
          end

          it "expect to compute its delta against the raw previous value" do
            expect(partitions["1"]["consumer_lag_d"]).to eq(-5)
          end
        end
      end
    end
  end
end
