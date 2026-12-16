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

      it "decorates every partition, including the ones this consumer does not fetch" do
        expect(partitions["-1"]["age_d"]).to eq(100)
        expect(partitions["0"]["consumer_lag_d"]).to eq(-10)
        expect(partitions["1"]["consumer_lag_d"]).to eq(-5)
        expect(partitions["2"]["consumer_lag_d"]).to eq(-5)
      end
    end
  end
end
