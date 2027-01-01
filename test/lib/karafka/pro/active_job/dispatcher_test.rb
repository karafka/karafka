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
  let(:producer_produce_async_calls) { [] }
  let(:variant_produce_async_calls) { [] }
  let(:produce_sync_calls) { [] }
  let(:producer_produce_many_async_calls) { [] }
  let(:produce_many_sync_calls) { [] }
  let(:variant_produce_many_async_calls) { [] }
  let(:schedule_calls) { [] }

  let(:dispatcher) { described_class.new }

  let(:current_time) { Time.now }

  before do
    # Read before the stub, as it uses the stubbed method
    current_time
    Time.stubs(:now).returns(current_time)
  end

  let(:job_class) do
    Class.new(ActiveJob::Base) do
      extend Karafka::ActiveJob::JobExtensions
    end
  end

  let(:job_class2) do
    Class.new(ActiveJob::Base) do
      extend Karafka::ActiveJob::JobExtensions

      queue_as :test2

      karafka_options(dispatch_many_method: :produce_many_sync)
    end
  end

  let(:job) { job_class.new }
  let(:serialized_payload) { ActiveSupport::JSON.encode(job.serialize) }

  describe "#dispatch" do
    context "when we dispatch without any changes to the defaults" do
      before { Karafka.producer.stubs(:produce_async).with { |*args| producer_produce_async_calls << args } }

      it "expect to use proper encoder and async producer to dispatch the job" do
        dispatcher.dispatch(job)

        assert_equal [[{ topic: job.queue_name, payload: serialized_payload }]], producer_produce_async_calls
      end
    end

    context "when we dispatch with a custom producer" do
      let(:variant) { Karafka.producer.with(max_wait_timeout: 100) }

      before do
        # The variant is a delegator, so a Mocha stub would land on the producer
        calls = variant_produce_async_calls
        variant.define_singleton_method(:produce_async) { |*args| calls << args }
        Karafka.producer.stubs(:produce_async).with { |*args| producer_produce_async_calls << args }

        job_class.karafka_options(producer: ->(_) { variant })

        dispatcher.dispatch(job)
      end

      it "expect to use proper producer to dispatch the job" do
        assert_equal [[{ topic: job.queue_name, payload: serialized_payload }]], variant_produce_async_calls
      end

      it "expect not to use the default producer" do
        assert_equal [], producer_produce_async_calls
      end
    end

    context "when we want to dispatch sync" do
      before do
        job_class.karafka_options(dispatch_method: :produce_sync)
        Karafka.producer.stubs(:produce_sync).with { |*args| produce_sync_calls << args }
      end

      it "expect to use proper encoder and sync producer to dispatch the job" do
        dispatcher.dispatch(job)

        assert_equal [[{ topic: job.queue_name, payload: serialized_payload }]], produce_sync_calls
      end
    end

    context "when we want to dispatch with partitioner using key" do
      let(:expected_args) do
        {
          topic: job.queue_name,
          payload: serialized_payload,
          key: job.job_id
        }
      end

      before do
        job_class.karafka_options(partitioner: ->(job) { job.job_id })
        Karafka.producer.stubs(:produce_async).with { |*args| producer_produce_async_calls << args }
      end

      it "expect to use its result alongside other options" do
        dispatcher.dispatch(job)

        assert_equal [[expected_args]], producer_produce_async_calls
      end
    end

    context "when we want to dispatch with partitioner using partition_key" do
      let(:expected_args) do
        {
          topic: job.queue_name,
          payload: serialized_payload,
          partition_key: job.job_id
        }
      end

      before do
        job_class.karafka_options(partitioner: ->(job) { job.job_id })
        job_class.karafka_options(partition_key_type: :partition_key)
        Karafka.producer.stubs(:produce_async).with { |*args| producer_produce_async_calls << args }
      end

      it "expect to use its result alongside other options" do
        dispatcher.dispatch(job)

        assert_equal [[expected_args]], producer_produce_async_calls
      end
    end
  end

  describe "#dispatch_many" do
    let(:jobs) { [job_class.new, job_class.new] }
    let(:jobs_messages) do
      [
        {
          topic: jobs[0].queue_name,
          payload: ActiveSupport::JSON.encode(jobs[0].serialize)
        },
        {
          topic: jobs[1].queue_name,
          payload: ActiveSupport::JSON.encode(jobs[1].serialize)
        }
      ]
    end

    context "when we dispatch without any changes to the defaults" do
      before { Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args } }

      it "expect to use proper encoder and async producer to dispatch the jobs" do
        dispatcher.dispatch_many(jobs)

        assert_equal [[jobs_messages]], producer_produce_many_async_calls
      end
    end

    context "when we want to dispatch sync" do
      before do
        job_class.karafka_options(dispatch_many_method: :produce_many_sync)
        Karafka.producer.stubs(:produce_many_sync).with { |*args| produce_many_sync_calls << args }
      end

      it "expect to use proper encoder and sync producer to dispatch the jobs" do
        dispatcher.dispatch_many(jobs)

        assert_equal [[jobs_messages]], produce_many_sync_calls
      end
    end

    context "when we want to dispatch with custom producer" do
      let(:variant) { Karafka.producer.with(max_wait_timeout: 100) }

      before do
        job_class.karafka_options(producer: ->(_) { variant })
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
        # The variant is a delegator, so a Mocha stub would land on the producer
        calls = variant_produce_many_async_calls
        variant.define_singleton_method(:produce_many_async) { |*args| calls << args }
        dispatcher.dispatch_many(jobs)
      end

      it "expect to use proper producer to dispatch the jobs" do
        assert_equal [[jobs_messages]], variant_produce_many_async_calls
      end

      it "expect not to use the default producer" do
        assert_equal [], producer_produce_many_async_calls
      end
    end

    context "when jobs have different dispatch many methods" do
      let(:jobs) { [job_class.new, job_class2.new] }
      let(:jobs_messages) do
        [
          {
            topic: jobs[0].queue_name,
            payload: ActiveSupport::JSON.encode(jobs[0].serialize)
          },
          {
            topic: jobs[1].queue_name,
            payload: ActiveSupport::JSON.encode(jobs[1].serialize)
          }
        ]
      end

      before do
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
        Karafka.producer.stubs(:produce_many_sync).with { |*args| produce_many_sync_calls << args }
      end

      it "expect to dispatch them with correct dispatching methods" do
        dispatcher.dispatch_many(jobs)

        assert_equal [[[jobs_messages[0]]]], producer_produce_many_async_calls
        assert_equal [[[jobs_messages[1]]]], produce_many_sync_calls
      end
    end

    context "when a job in the batch is scheduled for the future" do
      let(:proxy_topic) { "scheduled_jobs" }
      let(:proxy_message) { { topic: proxy_topic, key: "envelope", payload: "envelope" } }
      let(:scheduled_job) { job_class.new }
      let(:scheduled_at) { current_time + 3_600 }
      let(:jobs) { [job_class.new, scheduled_job] }

      before do
        job_class.karafka_options(scheduled_messages_topic: proxy_topic)
        scheduled_job.scheduled_at = scheduled_at
        Karafka::Pro::ScheduledMessages.stubs(:schedule).with { |*args| schedule_calls << args }.returns(proxy_message)
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
      end

      it "expect to wrap the future job with the scheduled messages envelope" do
        dispatcher.dispatch_many(jobs)

        expected = {
          message: {
            topic: scheduled_job.queue_name,
            payload: ActiveSupport::JSON.encode(scheduled_job.serialize)
          },
          epoch: scheduled_at.to_i,
          envelope: {
            topic: proxy_topic
          }
        }

        assert_equal [[expected]], schedule_calls
      end

      it "expect to dispatch the envelope in the same batch as the job running now" do
        dispatcher.dispatch_many(jobs)

        assert_equal [[[jobs_messages[0], proxy_message]]], producer_produce_many_async_calls
      end

      it "expect to keep the partitioner details of the future job" do
        job_class.karafka_options(partitioner: ->(job) { job.job_id })

        dispatcher.dispatch_many(jobs)

        expected = {
          key: scheduled_job.job_id,
          topic: scheduled_job.queue_name,
          payload: ActiveSupport::JSON.encode(scheduled_job.serialize)
        }

        assert_equal 1, schedule_calls.size
        assert_equal expected, schedule_calls.first.first[:message]
      end
    end

    context "when a future job uses its own dispatch many method" do
      let(:proxy_topic) { "scheduled_jobs" }
      let(:proxy_message) { { topic: proxy_topic, key: "envelope", payload: "envelope" } }
      let(:scheduled_job) { job_class2.new }
      let(:jobs) { [scheduled_job] }

      before do
        job_class2.karafka_options(scheduled_messages_topic: proxy_topic)
        scheduled_job.scheduled_at = current_time + 3_600
        Karafka::Pro::ScheduledMessages.stubs(:schedule).with { |*args| schedule_calls << args }.returns(proxy_message)
        Karafka.producer.stubs(:produce_many_sync).with { |*args| produce_many_sync_calls << args }
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
      end

      it "expect to dispatch the envelope with it and not with the default one" do
        dispatcher.dispatch_many(jobs)

        assert_equal [[[proxy_message]]], produce_many_sync_calls
        assert_empty producer_produce_many_async_calls
      end
    end

    context "when a future job uses its own producer" do
      let(:variant) { Karafka.producer.with(max_wait_timeout: 100) }
      let(:proxy_topic) { "scheduled_jobs" }
      let(:proxy_message) { { topic: proxy_topic, key: "envelope", payload: "envelope" } }
      let(:scheduled_job) { job_class.new }
      let(:jobs) { [scheduled_job] }

      before do
        job_class.karafka_options(
          scheduled_messages_topic: proxy_topic,
          producer: ->(_) { variant }
        )
        scheduled_job.scheduled_at = current_time + 3_600
        Karafka::Pro::ScheduledMessages.stubs(:schedule).with { |*args| schedule_calls << args }.returns(proxy_message)
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
        # The variant is a delegator, so a Mocha stub would land on the producer
        calls = variant_produce_many_async_calls
        variant.define_singleton_method(:produce_many_async) { |*args| calls << args }
      end

      it "expect to dispatch the envelope with it" do
        dispatcher.dispatch_many(jobs)

        assert_equal [[[proxy_message]]], variant_produce_many_async_calls
      end

      it "expect not to use the default producer for the envelope" do
        dispatcher.dispatch_many(jobs)

        assert_empty producer_produce_many_async_calls
      end
    end

    context "when every job in the batch is scheduled for the future" do
      let(:proxy_topic) { "scheduled_jobs" }
      let(:proxy_message) { { topic: proxy_topic, key: "envelope", payload: "envelope" } }
      let(:jobs) { [job_class.new, job_class.new] }

      before do
        job_class.karafka_options(scheduled_messages_topic: proxy_topic)
        jobs.each { |job| job.scheduled_at = current_time + 3_600 }
        Karafka::Pro::ScheduledMessages.stubs(:schedule).with { |*args| schedule_calls << args }.returns(proxy_message)
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
      end

      it "expect to dispatch all the envelopes in one batch" do
        dispatcher.dispatch_many(jobs)

        assert_equal [[[proxy_message, proxy_message]]], producer_produce_many_async_calls
      end
    end

    context "when a job in the batch is scheduled in the past" do
      let(:scheduled_job) { job_class.new }
      let(:jobs) { [job_class.new, scheduled_job] }

      before do
        scheduled_job.scheduled_at = current_time - 3_600
        Karafka::Pro::ScheduledMessages.stubs(:schedule).with { |*args| schedule_calls << args }
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
      end

      it "expect to dispatch it as an ordinary job, without an envelope" do
        dispatcher.dispatch_many(jobs)

        assert_empty schedule_calls
        assert_equal [[jobs_messages]], producer_produce_many_async_calls
      end
    end

    context "when a future job has no scheduled messages topic" do
      let(:scheduled_job) { job_class.new }
      let(:jobs) { [job_class.new, scheduled_job] }

      before do
        scheduled_job.scheduled_at = current_time + 3_600
        Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args }
      end

      it "expect to refuse the batch before dispatching any of its jobs" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { dispatcher.dispatch_many(jobs) }

        assert_empty producer_produce_many_async_calls
      end
    end

    context "when the batch is empty" do
      let(:jobs) { [] }

      before { Karafka.producer.stubs(:produce_many_async).with { |*args| producer_produce_many_async_calls << args } }

      it "expect not to dispatch anything" do
        dispatcher.dispatch_many(jobs)

        assert_empty producer_produce_many_async_calls
      end
    end
  end

  describe "#dispatch_at" do
    let(:timestamp) { current_time + 3600 }
    let(:proxy_topic) { "scheduled_jobs" }
    let(:proxy_message) do
      {
        topic: proxy_topic,
        payload: serialized_payload,
        epoch: timestamp.to_i,
        envelope: {
          topic: proxy_topic
        }
      }
    end

    let(:stubbed_schedule) { true }

    before do
      job_class.karafka_options(scheduled_messages_topic: proxy_topic)
      Karafka.producer.stubs(:produce_async).with { |*args| producer_produce_async_calls << args }

      next unless stubbed_schedule

      Karafka::Pro::ScheduledMessages.stubs(:schedule).with { |*args| schedule_calls << args }.returns(proxy_message)
    end

    it "expects to use scheduled messages feature with correct parameters" do
      dispatcher.dispatch_at(job, timestamp)

      expected = {
        message: {
          topic: job.queue_name,
          payload: serialized_payload
        },
        epoch: timestamp.to_i,
        envelope: {
          topic: proxy_topic
        }
      }

      assert_equal [[expected]], schedule_calls

      assert_equal [[proxy_message]], producer_produce_async_calls
    end

    context "when scheduled_messages_topic is not defined" do
      it "raises an error" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) { job_class.karafka_options(scheduled_messages_topic: nil) }
      end
    end

    context "when scheduled_messages_topic is not scheduled messages topic" do
      let(:stubbed_schedule) { false }

      before { job_class.karafka_options(scheduled_messages_topic: "not-a-proper-proxy") }

      it "raises an error" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) { dispatcher.dispatch_at(job, timestamp) }
      end
    end
  end
end
