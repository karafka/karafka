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

require "weakref"

RSpec.describe_current do
  subject(:estimator) { described_class.new(concurrency: 5, **settings) }

  let(:settings) { {} }
  let(:distributors) { Karafka::Pro::Processing::ConsumerGroups::VirtualPartitions::Distributors }

  let(:distributor_config) do
    Struct.new(:partitioner, :reducer, :max_partitions).new(
      ->(message) { message.raw_key },
      ->(key) { key.to_s.sum % 5 },
      5
    )
  end

  def build_messages(keys, partition: 0, topic: "orders")
    keys.each_with_index.map do |key, offset|
      build(:messages_message, raw_key: key, offset: offset, partition: partition, topic: topic)
    end
  end

  describe "#initialize" do
    context "when settings are invalid" do
      subject(:estimator) { described_class.new(concurrency: 0) }

      it do
        expect { estimator }.to raise_error(Karafka::Errors::InvalidConfigurationError)
      end
    end

    context "when distribution is unknown" do
      let(:settings) { { distribution: :random } }

      it do
        expect { estimator }.to raise_error(Karafka::Errors::InvalidConfigurationError)
      end
    end

    [nil, "false", 0].each do |value|
      context "when balanced_comparison is #{value.inspect}" do
        let(:settings) { { balanced_comparison: value } }

        it do
          expect { estimator }.to raise_error(
            Karafka::Errors::InvalidConfigurationError,
            /balanced_comparison.*must be true or false/
          )
        end
      end
    end
  end

  describe "#analyze" do
    subject(:result) { estimator.analyze(messages) }

    let(:messages) { build_messages(Array.new(200) { |i| "key-#{i % 20}" }) }

    it "uses the app concurrency and max messages by default" do
      expect(described_class.new.analyze(messages)[:settings]).to eq(
        concurrency: Karafka::App.config.concurrency,
        distribution: :consistent,
        batch_size: Karafka::App.config.max_messages,
        sample_size: 10_000,
        custom_partitioner: false,
        custom_reducer: false
      )
    end

    context "with the balanced distribution" do
      let(:settings) { { distribution: :balanced } }

      it { expect(result[:settings][:distribution]).to eq(:balanced) }
    end

    context "when the estimator defaults are configured" do
      let(:estimator_config) { Karafka::App.config.consumer_groups.virtual_partitions.estimator }
      let(:original_config) { estimator_config.to_h }

      before do
        original_config
        estimator_config.distribution = :balanced
        estimator_config.sample_size = 20
      end

      after do
        estimator_config.distribution = original_config[:distribution]
        estimator_config.sample_size = original_config[:sample_size]
      end

      it "uses them" do
        expect(described_class.new.analyze(messages)[:settings]).to include(
          distribution: :balanced,
          sample_size: 20
        )
      end
    end

    it { expect(result.keys.first).to eq(:format_version) }
    it { expect(result[:format_version]).to eq(described_class::FORMAT_VERSION) }
    it { expect(result[:topic_name]).to eq("orders") }
    it { expect(result[:partitions].keys).to eq([0]) }
    it { expect(result[:partitions][0][:messages]).to eq(200) }
    it { expect(result[:partitions][0][:batches]).to eq(2) }
    it { expect(result[:partitions][0][:avg_unique_keys]).to eq(20.0) }
    it { expect(result[:summary][:messages]).to eq(200) }
    it { expect(result[:summary]).not_to have_key(:batches_details) }

    it "is deeply frozen" do
      expect(result).to be_frozen
      expect(result[:settings]).to be_frozen
      expect(result[:partitions][0]).to be_frozen
      expect(result[:partitions][0][:active_vps]).to be_frozen
    end

    it "survives JSON serialization" do
      parsed = JSON.parse(result.to_json)

      expect(parsed["format_version"]).to eq(described_class::FORMAT_VERSION)
      expect(parsed["topic_name"]).to eq("orders")
      expect(parsed["settings"]["distribution"]).to eq("consistent")
      expect(parsed["partitions"]["0"]["messages"]).to eq(200)
      expect(parsed["partitions"]["0"]["verdict"]).to eq(result[:partitions][0][:verdict].to_s)
      expect(parsed["summary"]["score"]).to eq(result[:summary][:score])
      expect(parsed["summary"]["active_vps"]).to eq(result[:summary][:active_vps].transform_keys(&:to_s))
    end

    it "does not freeze the topic of the messages" do
      topic_name = +"orders"

      estimator.analyze(build_messages(%w[a b], topic: topic_name))

      expect(topic_name).not_to be_frozen
    end

    it "does not include key values" do
      values = []
      collect = lambda do |object|
        case object
        when Hash then object.each_value { |value| collect.call(value) }
        when Array then object.each { |value| collect.call(value) }
        else values << object
        end
      end

      collect.call(described_class.new(details: true).analyze(messages))

      expect(values.grep(String)).to eq(["orders"])
    end

    context "when all messages have the same key" do
      let(:messages) { build_messages(Array.new(200) { "same" }) }

      it { expect(result[:summary][:avg_active_vps]).to eq(1.0) }
      it { expect(result[:summary][:single_vp_batches]).to eq(result[:summary][:batches]) }
      it { expect(result[:summary][:poor_batches]).to eq(2) }
      it { expect(result[:summary][:avg_speedup]).to eq(1.0) }
      it { expect(result[:summary][:verdict]).to eq(:not_recommended) }
    end

    context "when there are as many distinct keys as concurrency or more" do
      let(:settings) { { reducer: ->(key) { key.to_i % 5 } } }
      let(:messages) { build_messages(Array.new(200) { |i| (i % 10).to_s }) }

      it { expect(result[:summary][:avg_utilization]).to eq(100.0) }
      it { expect(result[:summary][:avg_parallelization]).to eq(100.0) }
      it { expect(result[:summary][:avg_load_imbalance]).to eq(0.0) }
      it { expect(result[:summary][:avg_speedup]).to eq(5.0) }
      it { expect(result[:summary][:score]).to eq(100) }
      it { expect(result[:summary][:verdict]).to eq(:recommended) }
      it { expect(result[:settings][:custom_reducer]).to be(true) }
    end

    context "when concurrency is 1" do
      let(:settings) { { concurrency: 1 } }

      it { expect(result[:summary][:active_vps]).to eq(min: 1, median: 1, max: 1) }
      it { expect(result[:summary][:collapsed_batches]).to eq(0) }
      it { expect(result[:summary]).to include(score: nil, verdict: :not_recommended) }

      context "when reducer raises" do
        let(:settings) { { concurrency: 1, reducer: ->(_) { raise StandardError } } }

        it "does not run it" do
          expect(result[:summary]).to include(avg_unique_keys: 20.0)
        end
      end
    end

    context "when partitioner raises" do
      let(:settings) { { partitioner: ->(_) { raise StandardError } } }

      it { expect { result }.not_to raise_error }
      it { expect(result[:summary][:collapsed_batches]).to eq(2) }
      it { expect(result[:summary][:single_vp_batches]).to eq(2) }
      it { expect(result[:settings][:custom_partitioner]).to be(true) }
    end

    context "when partitioner raises for one batch only" do
      let(:settings) do
        { partitioner: ->(message) { (message.offset == 150) ? raise(StandardError) : message.offset } }
      end

      it "counts no keys in the collapsed batch" do
        expect(result[:summary]).to include(avg_unique_keys: 50.0, avg_null_keys: 0.0)
      end

      it { expect(result[:summary][:collapsed_batches]).to eq(1) }
      it { expect(result[:summary][:active_vps]).to eq(min: 1, median: 3.0, max: 5) }

      it "has no load imbalance in the collapsed batch details" do
        details = described_class.new(concurrency: 5, details: true, **settings)
          .analyze(messages)[:partitions][0][:batches_details]

        expect(details.map { |batch| batch[:collapsed] }).to eq([false, true])
        expect(details[1][:load_imbalance]).to be_nil
        expect(details[0][:load_imbalance]).not_to be_nil
      end
    end

    context "when partitioner raises for one of uneven batches" do
      let(:settings) do
        {
          partitioner: lambda do |message|
            raise(StandardError) if message.offset == 150

            (message.offset % 10 < 6) ? 0 : 1
          end
        }
      end

      it "leaves the collapsed batch out of the load imbalance" do
        expect(result[:summary]).to include(collapsed_batches: 1, avg_load_imbalance: 20.0)
      end
    end

    context "when partitioner raises with concurrency of 1" do
      let(:settings) { { concurrency: 1, partitioner: ->(_) { raise StandardError } } }

      it { expect(result[:summary][:collapsed_batches]).to eq(0) }
    end

    context "when the partitioner is not deterministic" do
      let(:settings) { { batch_size: 10, partitioner: ->(_) { calls << calls.size } } }
      let(:messages) { build_messages(Array.new(10) { "same" }) }
      let(:calls) { [] }

      it "runs it once per message" do
        result

        expect(calls.size).to eq(10)
      end
    end

    context "with a partly spread batch with null keys" do
      let(:settings) { { concurrency: 4, batch_size: 8, reducer: ->(key) { key.to_i % 4 } } }
      let(:messages) { build_messages(["0", "0", "0", "0", "1", "1", nil, nil]) }

      it "computes the exact metrics" do
        expect(result[:summary]).to include(
          avg_unique_keys: 3.0,
          avg_null_keys: 2.0,
          avg_active_vps: 2.0,
          avg_utilization: 50.0,
          avg_load_imbalance: 50.0,
          avg_parallelization: 11.1,
          avg_speedup: 1.3,
          poor_batches: 1,
          single_vp_batches: 0,
          score: 18,
          verdict: :not_recommended
        )
      end
    end

    context "with a load imbalance above 100%" do
      let(:settings) { { concurrency: 4, batch_size: 10, reducer: ->(key) { key.to_i % 4 } } }
      let(:messages) { build_messages(Array.new(7) { "0" } + %w[1 2 3]) }

      it "does not let the imbalance lower the score below its weight" do
        expect(result[:summary]).to include(
          avg_utilization: 100.0,
          avg_load_imbalance: 103.9,
          avg_parallelization: 14.3,
          score: 20,
          verdict: :not_recommended
        )
      end
    end

    context "with a slightly uneven batch" do
      let(:settings) { { concurrency: 4, batch_size: 9, reducer: ->(key) { key.to_i % 4 } } }
      let(:messages) { build_messages(%w[0 0 0 1 1 2 2 3 3]) }

      it "computes the exact metrics" do
        expect(result[:summary]).to include(
          avg_load_imbalance: 19.2,
          avg_parallelization: 66.7,
          score: 75,
          verdict: :recommended
        )
      end
    end

    context "with a custom reducer that returns more groups than concurrency" do
      let(:settings) { { reducer: ->(key) { key.to_i % 50 } } }
      let(:messages) { build_messages(Array.new(200) { |i| (i % 50).to_s }) }

      it "caps the speedup at concurrency" do
        expect(result[:summary]).to include(avg_active_vps: 50.0, avg_speedup: 5.0)
      end
    end

    context "when comparing key shapes" do
      let(:settings) { { batch_size: 100 } }

      let(:two_equal_keys) { build_messages(Array.new(1_000) { |i| %w[a b][i % 2] }) }
      let(:hot_key_with_strays) { build_messages(Array.new(1_000) { |i| (i % 100 < 96) ? "hot" : "stray-#{i}" }) }
      let(:hot_key_with_unique_keys) { build_messages(Array.new(1_000) { |i| (i % 100 < 90) ? "hot" : "unique-#{i}" }) }

      def summary(messages, distribution: :consistent)
        described_class.new(concurrency: 5, distribution: distribution, **settings).analyze(messages)[:summary]
      end

      it "rates two equal keys as maybe" do
        expect(summary(two_equal_keys)).to include(avg_speedup: 2.0, verdict: :maybe)
      end

      %i[consistent balanced].each do |distribution|
        context "with the #{distribution} distribution" do
          it "does not rate a hot key with a few stray keys as maybe" do
            expect(summary(hot_key_with_strays, distribution: distribution)).to include(
              avg_speedup: 1.0,
              verdict: :not_recommended
            )
          end

          it "does not rate a hot key with unique keys as maybe" do
            expect(summary(hot_key_with_unique_keys, distribution: distribution)).to include(
              avg_speedup: 1.1,
              verdict: :not_recommended
            )
          end
        end
      end

      it "scores a higher speedup higher" do
        score = summary(two_equal_keys)[:score]

        expect(score).to be > summary(hot_key_with_strays)[:score]
        expect(score).to be > summary(hot_key_with_unique_keys)[:score]
      end

      context "with concurrency of 2" do
        def summary(messages)
          described_class.new(concurrency: 2, **settings).analyze(messages)[:summary]
        end

        it "does not rate a single key as maybe" do
          expect(summary(build_messages(Array.new(1_000) { "same" }))).to include(
            avg_speedup: 1.0,
            avg_load_imbalance: nil,
            verdict: :not_recommended
          )
        end

        it "does not rate a hot key with a few stray keys as maybe" do
          expect(summary(hot_key_with_strays)).to include(avg_speedup: 1.0, verdict: :not_recommended)
        end

        it "rates two equal keys as recommended" do
          expect(summary(two_equal_keys)).to include(avg_speedup: 2.0, verdict: :recommended)
        end
      end
    end

    context "when estimating the balanced distribution speedup" do
      let(:settings) { { details: true } }
      let(:messages) { build_messages(Array.new(200) { |i| %w[a f][i % 2] }) }

      it "estimates it next to the consistent one" do
        expect(result[:summary]).to include(avg_speedup: 1.0, avg_balanced_speedup: 2.0)
      end

      context "with the balanced distribution" do
        let(:settings) { { details: true, distribution: :balanced } }

        it { expect(result[:summary]).to include(avg_speedup: 2.0, avg_balanced_speedup: nil) }
        it { expect(result[:partitions][0][:batches_details].map { |batch| batch[:balanced_speedup] }).to eq([nil, nil]) }
      end

      context "when partitioner raises" do
        let(:settings) { { partitioner: ->(_) { raise StandardError } } }

        it { expect(result[:summary]).to include(avg_balanced_speedup: nil) }
      end

      context "when balanced_comparison is true" do
        let(:default_result) { described_class.new(concurrency: 5, details: true).analyze(messages) }
        let(:settings) { { details: true, balanced_comparison: true } }

        it { expect(result).to eq(default_result) }
      end

      context "when balanced_comparison is false" do
        let(:default_result) { described_class.new(concurrency: 5, details: true).analyze(messages) }
        let(:settings) { { details: true, balanced_comparison: false } }

        it "does not run the balanced distributor" do
          allow(distributors::Balanced).to receive(:new)

          result

          expect(distributors::Balanced).not_to have_received(:new)
        end

        it "has nil balanced speedups and all the other stats" do
          details = default_result[:partitions][0][:batches_details]

          expect(result[:summary]).to eq(default_result[:summary].merge(avg_balanced_speedup: nil))
          expect(result[:partitions][0][:batches_details])
            .to eq(details.map { |batch| batch.merge(balanced_speedup: nil) })
        end

        context "with the balanced distribution" do
          let(:settings) { { distribution: :balanced, balanced_comparison: false } }

          it { expect(result[:summary]).to include(avg_speedup: 2.0, avg_balanced_speedup: nil) }
        end
      end
    end

    context "with details" do
      let(:settings) { { details: true } }

      it { expect(result[:partitions][0][:batches_details].size).to eq(2) }
      it { expect(result[:partitions][0][:batches_details].first[:first_offset]).to eq(0) }
      it { expect(result[:partitions][0][:batches_details].last[:last_offset]).to eq(199) }

      it "survives JSON serialization" do
        details = JSON.parse(result.to_json)["partitions"]["0"]["batches_details"]

        expect(details.size).to eq(2)
        expect(details.first["first_offset"]).to eq(0)
        expect(details.first["group_sizes"]).to eq(result[:partitions][0][:batches_details].first[:group_sizes])
      end

      context "when messages are not in offset order" do
        let(:messages) { build_messages(Array.new(200) { |i| "key-#{i % 20}" }).reverse }

        it "batches them in offset order" do
          details = result[:partitions][0][:batches_details]

          expect(details.map { |batch| [batch[:first_offset], batch[:last_offset]] })
            .to eq([[0, 99], [100, 199]])
        end
      end
    end

    context "when messages come from many partitions" do
      let(:messages) do
        build_messages(Array.new(150) { |i| i.to_s }, partition: 1) +
          build_messages(Array.new(50) { |i| i.to_s }, partition: 0)
      end

      it { expect(result[:partitions].keys).to eq([0, 1]) }
      it { expect(result[:partitions][0][:batches]).to eq(1) }
      it { expect(result[:partitions][1][:batches]).to eq(2) }
      it { expect(result[:summary][:batches]).to eq(3) }
      it { expect(result[:summary][:messages]).to eq(200) }
    end

    context "with target_file" do
      subject(:result) { estimator.analyze(messages, target_file: target_file) }

      let(:dir) { Dir.mktmpdir }
      let(:target_file) { File.join(dir, "report.json") }

      after { FileUtils.rm_rf(dir) }

      it "writes the JSON report and returns the frozen result" do
        expect(result).to be_frozen
        expect(JSON.parse(File.read(target_file))).to eq(JSON.parse(result.to_json))
        expect(JSON.parse(File.read(target_file))["format_version"])
          .to eq(described_class::FORMAT_VERSION)
      end

      it "pretty prints the JSON report" do
        result

        expect(File.read(target_file)).to include("{\n  \"format_version\": 1,\n")
      end

      it "returns the same data as without target_file" do
        expect(result).to eq(estimator.analyze(messages))
      end

      context "when given as a Pathname" do
        let(:target_file) { Pathname.new(dir).join("report.json") }

        it "writes the JSON report there" do
          expected = JSON.parse(result.to_json)

          expect(JSON.parse(File.read(target_file))).to eq(expected)
        end
      end

      context "when the file already exists" do
        before { File.write(target_file, "old content" * 1_000) }

        it "writes the JSON report there" do
          expected = JSON.parse(result.to_json)

          expect(JSON.parse(File.read(target_file))).to eq(expected)
        end
      end

      context "when the directory does not exist" do
        let(:target_file) { File.join(dir, "missing", "report.json") }

        it { expect { result }.to raise_error(Errno::ENOENT) }
      end
    end

    context "when target_file is not given" do
      it "writes nothing" do
        allow(File).to receive(:write)

        result

        expect(File).not_to have_received(:write)
      end
    end

    context "when there are no messages" do
      let(:messages) { [] }

      it { expect(result[:partitions]).to eq({}) }
      it { expect(result[:summary]).to include(messages: 0, batches: 0, score: nil, verdict: nil) }
    end

    context "when comparing with the real distributors" do
      let(:settings) { { details: true, batch_size: 200, distribution: distribution } }
      let(:messages) { build_messages(Array.new(200) { |i| "key-#{(i * 7) % 13}" }) }
      let(:details) { result[:partitions][0][:batches_details].first }

      context "when consistent" do
        let(:distribution) { :consistent }
        let(:expected) { distributors::Consistent.new(distributor_config).call(messages) }

        it { expect(details[:active_vps]).to eq(expected.size) }
        it { expect(details[:group_sizes]).to eq(expected.values.map(&:size).sort.reverse) }
      end

      context "when balanced" do
        let(:distribution) { :balanced }
        let(:expected) { distributors::Balanced.new(distributor_config).call(messages) }

        it { expect(details[:active_vps]).to eq(expected.size) }
        it { expect(details[:group_sizes]).to eq(expected.values.map(&:size).sort.reverse) }
      end
    end

    context "when custom reducer returns groups outside of concurrency" do
      let(:settings) { { reducer: ->(key) { key.to_s.sum } } }

      it { expect(result[:summary][:avg_active_vps]).to eq(20.0) }
      it { expect(result[:summary][:avg_utilization]).to eq(100.0) }
    end
  end

  describe "#call" do
    let(:topic_name) { "orders" }
    let(:iterator) { instance_double(Karafka::Pro::Iterator) }
    let(:messages) { build_messages(Array.new(30) { |i| i.to_s }, partition: 1) }
    let(:settings) { { sample_size: 50 } }

    before do
      allow(Karafka::Pro::Iterator).to receive(:new).and_return(iterator)
      allow(iterator).to receive(:each) { |&block| messages.each(&block) }
      allow(Karafka::Admin).to receive(:topic_info).and_return(partition_count: 2)
    end

    it "does not freeze the given topic name" do
      topic_name = +"orders"

      estimator.call(topic_name)

      expect(topic_name).not_to be_frozen
    end

    it "samples all partitions through the iterator" do
      estimator.call(topic_name)

      expect(Karafka::Pro::Iterator)
        .to have_received(:new).with({ topic_name => { 0 => -50, 1 => -50 } })
    end

    it "reports empty partitions" do
      result = estimator.call(topic_name)

      expect(result[:partitions][0]).to include(messages: 0, batches: 0, score: nil, verdict: nil)
      expect(result[:partitions][1][:messages]).to eq(30)
      expect(result[:topic_name]).to eq(topic_name)
    end

    context "with target_file" do
      let(:dir) { Dir.mktmpdir }
      let(:target_file) { File.join(dir, "report.json") }

      after { FileUtils.rm_rf(dir) }

      it "writes the JSON report and returns the frozen result" do
        result = estimator.call(topic_name, target_file: target_file)

        expect(result).to be_frozen
        expect(JSON.parse(File.read(target_file))).to eq(JSON.parse(result.to_json))
      end
    end

    context "when partitions are interleaved" do
      let(:settings) { { sample_size: 50, batch_size: 10 } }
      let(:messages) do
        build_messages(Array.new(25) { |i| "a-#{i % 7}" }, partition: 0)
          .zip(build_messages(Array.new(25) { |i| "b-#{i % 3}" }, partition: 1))
          .flatten
      end

      it "estimates each partition as #analyze does" do
        expect(estimator.call(topic_name)[:partitions])
          .to eq(estimator.analyze(messages)[:partitions])
      end
    end

    context "when iterating" do
      let(:calls) { [] }
      let(:settings) do
        { batch_size: 10, balanced_comparison: false, reducer: ->(key) { (calls << key).size } }
      end

      let(:calls_seen) { [] }

      before do
        allow(iterator).to receive(:each) do |&block|
          messages.each do |message|
            calls_seen << calls.size
            block.call(message)
          end
        end
      end

      it "estimates each full batch without waiting for the rest" do
        estimator.call(topic_name)

        expect(calls_seen.values_at(9, 10, 20)).to eq([0, 10, 20])
      end
    end

    context "when partitioner raises for one message of interleaved partitions" do
      let(:partitioned) { [] }

      let(:settings) do
        {
          batch_size: 10,
          partitioner: lambda do |message|
            partitioned << [message.partition, message.offset]
            (partitioned.last == [1, 13]) ? raise(StandardError) : message.raw_key
          end
        }
      end

      let(:messages) do
        build_messages(Array.new(25) { |i| "a-#{i % 7}" }, partition: 0)
          .zip(build_messages(Array.new(25) { |i| "b-#{i % 3}" }, partition: 1))
          .flatten
      end

      it "collapses only the batch of that message" do
        partitions = estimator.call(topic_name)[:partitions]

        expect(partitions[0]).to include(batches: 3, collapsed_batches: 0)
        expect(partitions[1]).to include(batches: 3, collapsed_batches: 1)
      end

      it "does not run the partitioner for the rest of that batch" do
        estimator.call(topic_name)

        expect(partitioned.select { |partition, _| partition == 1 }.map(&:last))
          .to eq([*0..13, *20..24])
      end
    end

    context "when partitioner returns a slice of the payload" do
      let(:settings) do
        { batch_size: 1_000, partitioner: ->(message) { message.raw_payload[-1_000..] } }
      end

      let(:references) { [] }
      let(:alive) { [] }

      before do
        probes = Array.new(200) { WeakRef.new(Object.new) }
        GC.start
        skip("GC.start does not clear weak references") unless probes.count(&:weakref_alive?) < 20

        allow(iterator).to receive(:each) do |&block|
          200.times do |offset|
            # Slices of a frozen string reference that string itself
            message = build(
              :messages_message,
              raw_payload: offset.to_s.ljust(4_096, "x").freeze,
              offset: offset,
              partition: 0
            )
            references << [WeakRef.new(message), WeakRef.new(message.raw_payload)]
            block.call(message)
          end

          GC.start

          alive.replace(references.transpose.map { |refs| refs.count(&:weakref_alive?) })
        end
      end

      it "keeps neither the messages nor their payloads while the batch fills" do
        result = estimator.call(topic_name)

        expect(result[:summary]).to include(messages: 200, batches: 1)
        # A few can stay referenced from the stack
        expect(alive).to all(be < 20)
      end
    end

    context "when partitions are given" do
      it "samples only them" do
        estimator.call(topic_name, partitions: [1])

        expect(Karafka::Admin).not_to have_received(:topic_info)
        expect(Karafka::Pro::Iterator).to have_received(:new).with({ topic_name => { 1 => -50 } })
      end
    end
  end
end
