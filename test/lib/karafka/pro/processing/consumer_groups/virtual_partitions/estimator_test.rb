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

describe_current do
  let(:write_calls) { [] }
  let(:new_calls) { [] }
  let(:topic_info_calls) { [] }

  let(:estimator) { described_class.new(concurrency: 5, **settings) }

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
      let(:estimator) { described_class.new(concurrency: 0) }

      it do
        assert_raises(Karafka::Errors::InvalidConfigurationError) { estimator }
      end
    end

    context "when distribution is unknown" do
      let(:settings) { { distribution: :random } }

      it do
        assert_raises(Karafka::Errors::InvalidConfigurationError) { estimator }
      end
    end

    [nil, "false", 0].each do |value|
      context "when balanced_comparison is #{value.inspect}" do
        let(:settings) { { balanced_comparison: value } }

        it do
          error = assert_raises(Karafka::Errors::InvalidConfigurationError) { estimator }
          assert_match(/balanced_comparison.*must be true or false/, error.message)
        end
      end
    end
  end

  describe "#analyze" do
    let(:result) { estimator.analyze(messages) }

    let(:messages) { build_messages(Array.new(200) { |i| "key-#{i % 20}" }) }

    it "uses the app concurrency and max messages by default" do
      expected = {
        concurrency: Karafka::App.config.concurrency,
        distribution: :consistent,
        batch_size: Karafka::App.config.max_messages,
        sample_size: 10_000,
        custom_partitioner: false,
        custom_reducer: false
      }

      assert_equal expected, described_class.new.analyze(messages)[:settings]
    end

    context "with the balanced distribution" do
      let(:settings) { { distribution: :balanced } }

      it { assert_equal :balanced, result[:settings][:distribution] }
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
        expected = { distribution: :balanced, sample_size: 20 }

        assert_equal expected, described_class.new.analyze(messages)[:settings].slice(*expected.keys)
      end
    end

    it { assert_equal :format_version, result.keys.first }
    it { assert_equal described_class::FORMAT_VERSION, result[:format_version] }
    it { assert_equal "orders", result[:topic_name] }
    it { assert_equal [0], result[:partitions].keys }
    it { assert_equal 200, result[:partitions][0][:messages] }
    it { assert_equal 2, result[:partitions][0][:batches] }
    it { assert_equal 20.0, result[:partitions][0][:avg_unique_keys] }
    it { assert_equal 200, result[:summary][:messages] }
    it { assert_same false, result[:summary].key?(:batches_details) }

    it "is deeply frozen" do
      assert_predicate result, :frozen?
      assert_predicate result[:settings], :frozen?
      assert_predicate result[:partitions][0], :frozen?
      assert_predicate result[:partitions][0][:active_vps], :frozen?
    end

    it "survives JSON serialization" do
      parsed = JSON.parse(result.to_json)

      assert_equal described_class::FORMAT_VERSION, parsed["format_version"]
      assert_equal "orders", parsed["topic_name"]
      assert_equal "consistent", parsed["settings"]["distribution"]
      assert_equal 200, parsed["partitions"]["0"]["messages"]
      assert_equal result[:partitions][0][:verdict].to_s, parsed["partitions"]["0"]["verdict"]
      assert_equal result[:summary][:score], parsed["summary"]["score"]
      assert_equal result[:summary][:active_vps].transform_keys(&:to_s), parsed["summary"]["active_vps"]
    end

    it "does not freeze the topic of the messages" do
      topic_name = +"orders"

      estimator.analyze(build_messages(%w[a b], topic: topic_name))

      refute_predicate topic_name, :frozen?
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

      assert_equal ["orders"], values.grep(String)
    end

    context "when all messages have the same key" do
      let(:messages) { build_messages(Array.new(200) { "same" }) }

      it { assert_equal 1.0, result[:summary][:avg_active_vps] }
      it { assert_equal result[:summary][:batches], result[:summary][:single_vp_batches] }
      it { assert_equal 2, result[:summary][:poor_batches] }
      it { assert_equal 1.0, result[:summary][:avg_speedup] }
      it { assert_equal :not_recommended, result[:summary][:verdict] }
    end

    context "when there are as many distinct keys as concurrency or more" do
      let(:settings) { { reducer: ->(key) { key.to_i % 5 } } }
      let(:messages) { build_messages(Array.new(200) { |i| (i % 10).to_s }) }

      it { assert_equal 100.0, result[:summary][:avg_utilization] }
      it { assert_equal 100.0, result[:summary][:avg_parallelization] }
      it { assert_equal 0.0, result[:summary][:avg_load_imbalance] }
      it { assert_equal 5.0, result[:summary][:avg_speedup] }
      it { assert_equal 100, result[:summary][:score] }
      it { assert_equal :recommended, result[:summary][:verdict] }
      it { assert_same true, result[:settings][:custom_reducer] }
    end

    context "when concurrency is 1" do
      let(:settings) { { concurrency: 1 } }

      it { assert_equal({ min: 1, median: 1, max: 1 }, result[:summary][:active_vps]) }
      it { assert_equal 0, result[:summary][:collapsed_batches] }
      it { assert_equal({ score: nil, verdict: :not_recommended }, result[:summary].slice(:score, :verdict)) }

      context "when reducer raises" do
        let(:settings) { { concurrency: 1, reducer: ->(_) { raise StandardError } } }

        it "does not run it" do
          assert_equal({ avg_unique_keys: 20.0 }, result[:summary].slice(:avg_unique_keys))
        end
      end
    end

    context "when partitioner raises" do
      let(:settings) { { partitioner: ->(_) { raise StandardError } } }

      it { result }
      it { assert_equal 2, result[:summary][:collapsed_batches] }
      it { assert_equal 2, result[:summary][:single_vp_batches] }
      it { assert_same true, result[:settings][:custom_partitioner] }
    end

    context "when partitioner raises for one batch only" do
      let(:settings) do
        { partitioner: ->(message) { (message.offset == 150) ? raise(StandardError) : message.offset } }
      end

      it "counts no keys in the collapsed batch" do
        assert_equal({ avg_unique_keys: 50.0, avg_null_keys: 0.0 }, result[:summary].slice(:avg_unique_keys, :avg_null_keys))
      end

      it { assert_equal 1, result[:summary][:collapsed_batches] }
      it { assert_equal({ min: 1, median: 3.0, max: 5 }, result[:summary][:active_vps]) }

      it "has no load imbalance in the collapsed batch details" do
        details = described_class.new(concurrency: 5, details: true, **settings)
          .analyze(messages)[:partitions][0][:batches_details]

        assert_equal [false, true], details.map { |batch| batch[:collapsed] }
        assert_nil details[1][:load_imbalance]
        refute_nil details[0][:load_imbalance]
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
        assert_equal({ collapsed_batches: 1, avg_load_imbalance: 20.0 }, result[:summary].slice(:collapsed_batches, :avg_load_imbalance))
      end
    end

    context "when partitioner raises with concurrency of 1" do
      let(:settings) { { concurrency: 1, partitioner: ->(_) { raise StandardError } } }

      it { assert_equal 0, result[:summary][:collapsed_batches] }
    end

    context "when the partitioner is not deterministic" do
      let(:settings) { { batch_size: 10, partitioner: ->(_) { calls << calls.size } } }
      let(:messages) { build_messages(Array.new(10) { "same" }) }
      let(:calls) { [] }

      it "runs it once per message" do
        result

        assert_equal 10, calls.size
      end
    end

    context "with a partly spread batch with null keys" do
      let(:settings) { { concurrency: 4, batch_size: 8, reducer: ->(key) { key.to_i % 4 } } }
      let(:messages) { build_messages(["0", "0", "0", "0", "1", "1", nil, nil]) }

      it "computes the exact metrics" do
        expected = {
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
        }

        assert_equal expected, result[:summary].slice(*expected.keys)
      end
    end

    context "with a load imbalance above 100%" do
      let(:settings) { { concurrency: 4, batch_size: 10, reducer: ->(key) { key.to_i % 4 } } }
      let(:messages) { build_messages(Array.new(7) { "0" } + %w[1 2 3]) }

      it "does not let the imbalance lower the score below its weight" do
        expected = {
          avg_utilization: 100.0,
          avg_load_imbalance: 103.9,
          avg_parallelization: 14.3,
          score: 20,
          verdict: :not_recommended
        }

        assert_equal expected, result[:summary].slice(*expected.keys)
      end
    end

    context "with a slightly uneven batch" do
      let(:settings) { { concurrency: 4, batch_size: 9, reducer: ->(key) { key.to_i % 4 } } }
      let(:messages) { build_messages(%w[0 0 0 1 1 2 2 3 3]) }

      it "computes the exact metrics" do
        expected = {
          avg_load_imbalance: 19.2,
          avg_parallelization: 66.7,
          score: 75,
          verdict: :recommended
        }

        assert_equal expected, result[:summary].slice(*expected.keys)
      end
    end

    context "with a custom reducer that returns more groups than concurrency" do
      let(:settings) { { reducer: ->(key) { key.to_i % 50 } } }
      let(:messages) { build_messages(Array.new(200) { |i| (i % 50).to_s }) }

      it "caps the speedup at concurrency" do
        assert_equal({ avg_active_vps: 50.0, avg_speedup: 5.0 }, result[:summary].slice(:avg_active_vps, :avg_speedup))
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
        assert_equal({ avg_speedup: 2.0, verdict: :maybe }, summary(two_equal_keys).slice(:avg_speedup, :verdict))
      end

      %i[consistent balanced].each do |distribution|
        context "with the #{distribution} distribution" do
          it "does not rate a hot key with a few stray keys as maybe" do
            expected = {
              avg_speedup: 1.0,
              verdict: :not_recommended
            }

            assert_equal expected, summary(hot_key_with_strays, distribution: distribution).slice(*expected.keys)
          end

          it "does not rate a hot key with unique keys as maybe" do
            expected = {
              avg_speedup: 1.1,
              verdict: :not_recommended
            }

            assert_equal expected, summary(hot_key_with_unique_keys, distribution: distribution).slice(*expected.keys)
          end
        end
      end

      it "scores a higher speedup higher" do
        score = summary(two_equal_keys)[:score]

        assert_operator score, :>, summary(hot_key_with_strays)[:score]
        assert_operator score, :>, summary(hot_key_with_unique_keys)[:score]
      end

      context "with concurrency of 2" do
        def summary(messages)
          described_class.new(concurrency: 2, **settings).analyze(messages)[:summary]
        end

        it "does not rate a single key as maybe" do
          expected = {
            avg_speedup: 1.0,
            avg_load_imbalance: nil,
            verdict: :not_recommended
          }

          assert_equal expected, summary(build_messages(Array.new(1_000) { "same" })).slice(*expected.keys)
        end

        it "does not rate a hot key with a few stray keys as maybe" do
          assert_equal({ avg_speedup: 1.0, verdict: :not_recommended }, summary(hot_key_with_strays).slice(:avg_speedup, :verdict))
        end

        it "rates two equal keys as recommended" do
          assert_equal({ avg_speedup: 2.0, verdict: :recommended }, summary(two_equal_keys).slice(:avg_speedup, :verdict))
        end
      end
    end

    context "when estimating the balanced distribution speedup" do
      let(:settings) { { details: true } }
      let(:messages) { build_messages(Array.new(200) { |i| %w[a f][i % 2] }) }

      it "estimates it next to the consistent one" do
        assert_equal({ avg_speedup: 1.0, avg_balanced_speedup: 2.0 }, result[:summary].slice(:avg_speedup, :avg_balanced_speedup))
      end

      context "with the balanced distribution" do
        let(:settings) { { details: true, distribution: :balanced } }

        it { assert_equal({ avg_speedup: 2.0, avg_balanced_speedup: nil }, result[:summary].slice(:avg_speedup, :avg_balanced_speedup)) }
        it { assert_equal [nil, nil], result[:partitions][0][:batches_details].map { |batch| batch[:balanced_speedup] } }
      end

      context "when partitioner raises" do
        let(:settings) { { partitioner: ->(_) { raise StandardError } } }

        it { assert_equal({ avg_balanced_speedup: nil }, result[:summary].slice(:avg_balanced_speedup)) }
      end

      context "when balanced_comparison is true" do
        let(:default_result) { described_class.new(concurrency: 5, details: true).analyze(messages) }
        let(:settings) { { details: true, balanced_comparison: true } }

        it { assert_equal default_result, result }
      end

      context "when balanced_comparison is false" do
        let(:default_result) { described_class.new(concurrency: 5, details: true).analyze(messages) }
        let(:settings) { { details: true, balanced_comparison: false } }

        it "does not run the balanced distributor" do
          distributors::Balanced.expects(:new).never

          result
        end

        it "has nil balanced speedups and all the other stats" do
          details = default_result[:partitions][0][:batches_details]

          assert_equal(default_result[:summary].merge(avg_balanced_speedup: nil), result[:summary])
          assert_equal(
            details.map { |batch| batch.merge(balanced_speedup: nil) },
            result[:partitions][0][:batches_details]
          )
        end

        context "with the balanced distribution" do
          let(:settings) { { distribution: :balanced, balanced_comparison: false } }

          it { assert_equal({ avg_speedup: 2.0, avg_balanced_speedup: nil }, result[:summary].slice(:avg_speedup, :avg_balanced_speedup)) }
        end
      end
    end

    context "with details" do
      let(:settings) { { details: true } }

      it { assert_equal 2, result[:partitions][0][:batches_details].size }
      it { assert_equal 0, result[:partitions][0][:batches_details].first[:first_offset] }
      it { assert_equal 199, result[:partitions][0][:batches_details].last[:last_offset] }

      it "survives JSON serialization" do
        details = JSON.parse(result.to_json)["partitions"]["0"]["batches_details"]

        assert_equal 2, details.size
        assert_equal 0, details.first["first_offset"]
        assert_equal result[:partitions][0][:batches_details].first[:group_sizes], details.first["group_sizes"]
      end

      context "when messages are not in offset order" do
        let(:messages) { build_messages(Array.new(200) { |i| "key-#{i % 20}" }).reverse }

        it "batches them in offset order" do
          details = result[:partitions][0][:batches_details]

          assert_equal [[0, 99], [100, 199]], details.map { |batch| [batch[:first_offset], batch[:last_offset]] }
        end
      end
    end

    context "when messages come from many partitions" do
      let(:messages) do
        build_messages(Array.new(150) { |i| i.to_s }, partition: 1) +
          build_messages(Array.new(50) { |i| i.to_s }, partition: 0)
      end

      it { assert_equal [0, 1], result[:partitions].keys }
      it { assert_equal 1, result[:partitions][0][:batches] }
      it { assert_equal 2, result[:partitions][1][:batches] }
      it { assert_equal 3, result[:summary][:batches] }
      it { assert_equal 200, result[:summary][:messages] }
    end

    context "with target_file" do
      let(:result) { estimator.analyze(messages, target_file: target_file) }

      let(:dir) { Dir.mktmpdir }
      let(:target_file) { File.join(dir, "report.json") }

      after { FileUtils.rm_rf(dir) }

      it "writes the JSON report and returns the frozen result" do
        assert_predicate result, :frozen?
        assert_equal JSON.parse(result.to_json), JSON.parse(File.read(target_file))
        assert_equal described_class::FORMAT_VERSION, JSON.parse(File.read(target_file))["format_version"]
      end

      it "pretty prints the JSON report" do
        result

        assert_includes File.read(target_file), "{\n  \"format_version\": 1,\n"
      end

      it "returns the same data as without target_file" do
        assert_equal estimator.analyze(messages), result
      end

      context "when given as a Pathname" do
        let(:target_file) { Pathname.new(dir).join("report.json") }

        it "writes the JSON report there" do
          expected = JSON.parse(result.to_json)

          assert_equal expected, JSON.parse(File.read(target_file))
        end
      end

      context "when the file already exists" do
        before { File.write(target_file, "old content" * 1_000) }

        it "writes the JSON report there" do
          expected = JSON.parse(result.to_json)

          assert_equal expected, JSON.parse(File.read(target_file))
        end
      end

      context "when the directory does not exist" do
        let(:target_file) { File.join(dir, "missing", "report.json") }

        it { assert_raises(Errno::ENOENT) { result } }
      end
    end

    context "when target_file is not given" do
      it "writes nothing" do
        File.stubs(:write).with { |*args| write_calls << args }

        result

        assert_equal [], write_calls
      end
    end

    context "when there are no messages" do
      let(:messages) { [] }

      it { assert_equal({}, result[:partitions]) }
      it { assert_equal({ messages: 0, batches: 0, score: nil, verdict: nil }, result[:summary].slice(:messages, :batches, :score, :verdict)) }
    end

    context "when comparing with the real distributors" do
      let(:settings) { { details: true, batch_size: 200, distribution: distribution } }
      let(:messages) { build_messages(Array.new(200) { |i| "key-#{(i * 7) % 13}" }) }
      let(:details) { result[:partitions][0][:batches_details].first }

      context "when consistent" do
        let(:distribution) { :consistent }
        let(:expected) { distributors::Consistent.new(distributor_config).call(messages) }

        it { assert_equal expected.size, details[:active_vps] }
        it { assert_equal expected.values.map(&:size).sort.reverse, details[:group_sizes] }
      end

      context "when balanced" do
        let(:distribution) { :balanced }
        let(:expected) { distributors::Balanced.new(distributor_config).call(messages) }

        it { assert_equal expected.size, details[:active_vps] }
        it { assert_equal expected.values.map(&:size).sort.reverse, details[:group_sizes] }
      end
    end

    context "when custom reducer returns groups outside of concurrency" do
      let(:settings) { { reducer: ->(key) { key.to_s.sum } } }

      it { assert_equal 20.0, result[:summary][:avg_active_vps] }
      it { assert_equal 100.0, result[:summary][:avg_utilization] }
    end
  end

  describe "#call" do
    let(:topic_name) { "orders" }
    let(:iterator) { stub.responds_like_instance_of(Karafka::Pro::Iterator) }
    let(:messages) { build_messages(Array.new(30) { |i| i.to_s }, partition: 1) }
    let(:settings) { { sample_size: 50 } }

    before do
      Karafka::Pro::Iterator.stubs(:new).with { |*args| new_calls << args }.returns(iterator)
      batch = messages
      iterator.define_singleton_method(:each) { |&block| batch.each(&block) }
      Karafka::Admin.stubs(:topic_info).with { |*args| topic_info_calls << args }.returns(partition_count: 2)
    end

    it "does not freeze the given topic name" do
      topic_name = +"orders"

      estimator.call(topic_name)

      refute_predicate topic_name, :frozen?
    end

    it "samples all partitions through the iterator" do
      estimator.call(topic_name)

      assert_equal [[{ topic_name => { 0 => -50, 1 => -50 } }]], new_calls
    end

    it "reports empty partitions" do
      result = estimator.call(topic_name)

      assert_equal({ messages: 0, batches: 0, score: nil, verdict: nil }, result[:partitions][0].slice(:messages, :batches, :score, :verdict))
      assert_equal 30, result[:partitions][1][:messages]
      assert_equal topic_name, result[:topic_name]
    end

    context "with target_file" do
      let(:dir) { Dir.mktmpdir }
      let(:target_file) { File.join(dir, "report.json") }

      after { FileUtils.rm_rf(dir) }

      it "writes the JSON report and returns the frozen result" do
        result = estimator.call(topic_name, target_file: target_file)

        assert_predicate result, :frozen?
        assert_equal JSON.parse(result.to_json), JSON.parse(File.read(target_file))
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
        assert_equal estimator.analyze(messages)[:partitions], estimator.call(topic_name)[:partitions]
      end
    end

    context "when iterating" do
      let(:calls) { [] }
      let(:settings) do
        { batch_size: 10, balanced_comparison: false, reducer: ->(key) { (calls << key).size } }
      end
      let(:calls_seen) { [] }

      before do
        batch = messages
        reduced = calls
        seen = calls_seen
        iterator.singleton_class.remove_method(:each)
        iterator.define_singleton_method(:each) do |&block|
          batch.each do |message|
            seen << reduced.size
            block.call(message)
          end
        end
      end

      it "estimates each full batch without waiting for the rest" do
        estimator.call(topic_name)

        assert_equal [0, 10, 20], calls_seen.values_at(9, 10, 20)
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

        assert_equal({ batches: 3, collapsed_batches: 0 }, partitions[0].slice(:batches, :collapsed_batches))
        assert_equal({ batches: 3, collapsed_batches: 1 }, partitions[1].slice(:batches, :collapsed_batches))
      end

      it "does not run the partitioner for the rest of that batch" do
        estimator.call(topic_name)

        assert_equal [*0..13, *20..24], partitioned.select { |partition, _| partition == 1 }.map(&:last)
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

        refs = references
        live = alive
        test = self
        iterator.singleton_class.remove_method(:each)
        iterator.define_singleton_method(:each) do |&block|
          200.times do |offset|
            # Slices of a frozen string reference that string itself
            message = test.build(
              :messages_message,
              raw_payload: offset.to_s.ljust(4_096, "x").freeze,
              offset: offset,
              partition: 0
            )
            refs << [WeakRef.new(message), WeakRef.new(message.raw_payload)]
            block.call(message)
          end

          GC.start

          live.replace(refs.transpose.map { |ws| ws.count(&:weakref_alive?) })
        end
      end

      it "keeps neither the messages nor their payloads while the batch fills" do
        result = estimator.call(topic_name)

        assert_equal({ messages: 200, batches: 1 }, result[:summary].slice(:messages, :batches))
        # A few can stay referenced from the stack
        assert_equal 2, alive.size
        assert alive.all? { |count| count < 20 }
      end
    end

    context "when partitions are given" do
      it "samples only them" do
        estimator.call(topic_name, partitions: [1])

        assert_equal [], topic_info_calls
        assert_equal [[{ topic_name => { 1 => -50 } }]], new_calls
      end
    end
  end
end
