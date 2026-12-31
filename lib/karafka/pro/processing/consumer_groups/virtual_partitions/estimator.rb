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

module Karafka
  module Pro
    module Processing
      module ConsumerGroups
        module VirtualPartitions
          # Estimates how well Virtual Partitions would parallelize the data of a topic.
          #
          # It samples the most recent messages of each partition, slices them into batches the
          # way a consumer would receive them and runs each batch through the real Virtual
          # Partitions distributors. It returns plain data only and prints nothing. The result can
          # be saved as a JSON report and displayed with `karafka vps report`.
          #
          # It does not read the topic routing Virtual Partitions setup. It does not matter if the
          # topic already uses Virtual Partitions or not.
          #
          # @note Applies to consumer groups only. Share groups have no per-key ordering, so this
          #   estimate does not apply to them.
          #
          # @note The estimate assumes the same processing cost for each message. It does not
          #   model the worker pool that is shared with other partitions and topics.
          #
          # @note The estimate assumes full batches of `batch_size` messages, as a consumer gets
          #   when it processes a backlog. A consumer that is caught up gets smaller batches, which
          #   parallelize less.
          #
          # @example
          #   vps = Karafka::Pro::Processing::ConsumerGroups::VirtualPartitions
          #   estimator = vps::Estimator.new(
          #     partitioner: ->(message) { message.headers["order_id"] }
          #   )
          #   estimator.call("orders", target_file: "report.json")
          #   # then, in the shell: bundle exec karafka vps report
          class Estimator
            # Version of the result structure. Raise it whenever the result structure changes in a
            # way the report renderer depends on (keys renamed, removed or added, or a value type or
            # meaning changed).
            FORMAT_VERSION = 1

            # Settings used by the real distributors
            DistributorConfig = Struct.new(:partitioner, :reducer, :max_partitions)

            # Distributors per distribution name
            DISTRIBUTORS = {
              consistent: Distributors::Consistent,
              balanced: Distributors::Balanced
            }.freeze

            # What the distributors and the batch stats need from a message
            Entry = Struct.new(:key, :offset)

            # Entries of one batch. `failed` is true once the partitioner raised for one of them
            Batch = Struct.new(:entries, :failed)

            private_constant :DistributorConfig, :DISTRIBUTORS, :Entry, :Batch

            # @param concurrency [Integer] number of virtual partitions (max partitions) to
            #   estimate for. Defaults to `Karafka::App.config.concurrency`. Below 2 nothing is
            #   parallelized, so non-empty results have no score and the `:not_recommended` verdict.
            # @param partitioner [#call, nil] virtual partitioner that receives a message. When
            #   `nil`, messages are grouped by `message.raw_key`.
            # @param reducer [#call, nil] reducer used by the `:consistent` distribution. When
            #   `nil`, the routing default (`key.to_s.sum % concurrency`) is used.
            # @param distribution [Symbol] `:consistent` or `:balanced`. Defaults to
            #   `consumer_groups.virtual_partitions.estimator.distribution`.
            # @param batch_size [Integer] number of messages in a batch. Defaults to
            #   `Karafka::App.config.max_messages`.
            # @param sample_size [Integer] number of most recent messages to sample per partition.
            #   Defaults to `consumer_groups.virtual_partitions.estimator.sample_size`.
            # @param details [Boolean] should the result also include per-batch details
            # @param balanced_comparison [Boolean] should a `:consistent` estimate also run the
            #   `:balanced` distribution to compare their speedups. When `false`, the balanced
            #   speedups in the result are `nil`. The `:balanced` distribution has nothing to
            #   compare, so they are always `nil` there.
            # @raise [Karafka::Errors::InvalidConfigurationError] when settings are invalid
            def initialize(
              concurrency: Karafka::App.config.concurrency,
              partitioner: nil,
              reducer: nil,
              distribution: Karafka::App.config.consumer_groups.virtual_partitions.estimator.distribution,
              batch_size: Karafka::App.config.max_messages,
              sample_size: Karafka::App.config.consumer_groups.virtual_partitions.estimator.sample_size,
              details: false,
              balanced_comparison: true
            )
              Contracts::Estimator.new.validate!(
                {
                  concurrency: concurrency,
                  partitioner: partitioner,
                  reducer: reducer,
                  distribution: distribution,
                  batch_size: batch_size,
                  sample_size: sample_size,
                  details: details,
                  balanced_comparison: balanced_comparison
                }
              )

              @concurrency = concurrency
              @partitioner = partitioner || ->(message) { message.raw_key }
              @reducer = reducer || ->(key) { key.to_s.sum % concurrency }
              @batch_size = batch_size
              @sample_size = sample_size
              @distributor_class = DISTRIBUTORS.fetch(distribution)
              @compare_balanced = balanced_comparison && distribution == :consistent
              @result_builder = ResultBuilder.new(
                settings: {
                  concurrency: concurrency,
                  distribution: distribution,
                  batch_size: batch_size,
                  sample_size: sample_size,
                  custom_partitioner: !partitioner.nil?,
                  custom_reducer: !reducer.nil?
                },
                details: details
              )
            end

            # Reads the most recent messages of the topic partitions and estimates them. It keeps
            # only the key and the offset of each message, so the partitioner runs as messages are
            # read.
            #
            # @param topic_name [String] name of the topic
            # @param partitions [Array<Integer>, nil] partitions to sample. All when `nil`.
            # @param target_file [String, Pathname, nil] path to write the JSON report to. Nothing
            #   is written when nil.
            # @return [Hash] frozen estimation result
            def call(topic_name, partitions: nil, target_file: nil)
              partitions ||= (0...Karafka::Admin.topic_info(topic_name).fetch(:partition_count)).to_a

              buffers = partitions.to_h { |partition| [partition, Batch.new([], false)] }
              partitions_batches = partitions.to_h { |partition| [partition, []] }

              iterator = Karafka::Pro::Iterator.new(
                { topic_name => partitions.to_h { |partition| [partition, -@sample_size] } }
              )

              # The iterator yields each partition in offset order, so batches are built while
              # iterating and only their stats are kept
              iterator.each do |message|
                partition = message.partition
                buffer = buffers[partition]
                add_entry(buffer, message)

                next if buffer.entries.size < @batch_size

                partitions_batches[partition] << analyze_batch(buffer)
                buffers[partition] = Batch.new([], false)
              end

              buffers.each do |partition, buffer|
                partitions_batches[partition] << analyze_batch(buffer) unless buffer.entries.empty?
              end

              save(@result_builder.call(topic_name, partitions_batches), target_file)
            end

            # Estimates given messages without connecting to Kafka
            #
            # @param messages [Array<Karafka::Messages::Message>] messages of one topic
            # @param target_file [String, Pathname, nil] path to write the JSON report to. Nothing
            #   is written when nil.
            # @return [Hash] frozen estimation result
            def analyze(messages, target_file: nil)
              partitions_batches = messages.group_by(&:partition).transform_values do |partition_messages|
                partition_messages
                  .sort_by(&:offset)
                  .each_slice(@batch_size)
                  .map { |batch_messages| analyze_batch(build_batch(batch_messages)) }
              end

              save(@result_builder.call(messages.first&.topic, partitions_batches), target_file)
            end

            private

            # @param result [Hash] estimation result
            # @param target_file [String, Pathname, nil]
            # @return [Hash] the given result
            def save(result, target_file)
              File.write(target_file, JSON.pretty_generate(result)) if target_file

              result
            end

            # @param messages [Array<Karafka::Messages::Message>] messages of one batch
            # @return [Batch]
            def build_batch(messages)
              batch = Batch.new([], false)
              messages.each { |message| add_entry(batch, message) }
              batch
            end

            # Adds the key and the offset of the message to the batch. Once the partitioner raises,
            # it does not run for the rest of the batch, as in the real processing.
            #
            # @param batch [Batch]
            # @param message [Karafka::Messages::Message]
            def add_entry(batch, message)
              key = nil

              begin
                key = @partitioner.call(message) unless batch.failed
              rescue
                batch.failed = true
              end

              # A key cut from the payload can share its memory and keep the whole payload alive.
              # `#dup` would still share it, `+` always copies.
              key += "" if key.instance_of?(String)

              batch.entries << Entry.new(key, message.offset)
            end

            # Runs one batch through the distributor the way the real processing does
            #
            # @param batch [Batch]
            # @return [Hash] batch stats
            def analyze_batch(batch)
              entries = batch.entries
              failed = batch.failed
              balanced_groups = nil

              if @concurrency > 1 && !failed
                begin
                  config = DistributorConfig.new(:key.to_proc, @reducer, @concurrency)
                  groups = @distributor_class.new(config).call(entries)
                  balanced_groups = Distributors::Balanced.new(config).call(entries) if @compare_balanced
                rescue
                  failed = true
                end
              end

              groups = { 0 => entries } if failed || @concurrency == 1
              keys = failed ? [] : entries.map(&:key)

              size = entries.size
              sizes = groups.each_value.map(&:size).sort!.reverse!
              largest = sizes.first
              active_vps = sizes.size
              speedup = speedup(size, largest)

              {
                first_offset: entries.first.offset,
                last_offset: entries.last.offset,
                messages: size,
                collapsed: failed && @concurrency > 1,
                unique_keys: keys.uniq.size,
                null_keys: keys.count(nil),
                active_vps: active_vps,
                group_sizes: sizes,
                utilization: [active_vps * 100.0 / @concurrency, 100.0].min,
                # One group (e.g. a collapsed batch) is not a measure of how evenly keys spread
                load_imbalance: (active_vps == 1) ? nil : coefficient_of_variation(sizes),
                parallelization: (@concurrency > 1) ? (speedup - 1) * 100 / (@concurrency - 1) : 0.0,
                speedup: speedup,
                balanced_speedup: balanced_groups && speedup(size, balanced_groups.each_value.map(&:size).max)
              }
            end

            # @param size [Integer] batch size
            # @param largest [Integer] size of the largest group
            # @return [Float] speedup over processing the batch as one group
            def speedup(size, largest)
              # More groups than concurrency still run on at most concurrency workers
              [size.to_f / largest, @concurrency].min
            end

            # @param sizes [Array<Integer>] group sizes
            # @return [Float] coefficient of variation of the sizes in %
            def coefficient_of_variation(sizes)
              mean = sizes.sum.fdiv(sizes.size)
              variance = sizes.sum { |size| (size - mean)**2 } / sizes.size

              Math.sqrt(variance) * 100 / mean
            end
          end
        end
      end
    end
  end
end
