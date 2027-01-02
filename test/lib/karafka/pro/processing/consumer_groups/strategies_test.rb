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
  let(:client_pause_calls) { [] }
  let(:hold_calls) { [] }

  # Minitest reserves `message`
  let(:consumed_message) { build(:messages_message) }
  let(:coordinator) { build(:processing_coordinator_pro, seek_offset: 0, topic: topic) }
  let(:topic) { build(:routing_topic) }
  let(:client) do
    stub(pause: true, assignment_lost?: false).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
  end
  let(:messages_batch) do
    Karafka::Messages::Builders::Messages.call([consumed_message], topic, 0, Time.now)
  end
  let(:pause_args) { [0, 100] }
  let(:consumer_class) do
    args = pause_args

    ClassBuilder.inherit(Karafka::BaseConsumer) do
      define_method(:consume) { pause(*args) }
    end
  end
  let(:consumer) do
    consumer = consumer_class.new
    consumer.client = client
    consumer.coordinator = coordinator
    consumer.messages = messages_batch
    consumer
  end

  strategies = Karafka::Pro::Processing::ConsumerGroups::StrategySelector.new.strategies

  strategies
    .select { |strategy| strategy::FEATURES.include?(:virtual_partitions) }
    .each do |strategy|
      context "when having VP strategy: #{strategy}" do
        let(:topic) do
          topic = build(:routing_topic)
          topic.virtual_partitions(partitioner: true)
          topic
        end

        it "expect all of them to have #collapsed? method" do
          assert_same true, strategy.method_defined?(:collapsed?)
        end

        it "expect all of them to have #failing? method" do
          assert_same true, strategy.method_defined?(:failing?)
        end

        context "when using VPs and VPs virtual marking" do
          before { consumer.singleton_class.include(strategy) }

          it "expect #handle_before_schedule_consume to always register virtual offsets groups" do
            consumer.send(:handle_before_schedule_consume)

            refute_empty coordinator.virtual_offset_manager.groups
          end
        end
      end
    end

  strategies
    .select { |strategy| strategy::FEATURES.include?(:virtual_partitions) }
    .select { |strategy| strategy::FEATURES.include?(:dead_letter_queue) }
    .each do |strategy|
      context "when having DLQ and VP strategy: #{strategy}" do
        it "expect to include the Dlq::Vp strategy in the chain" do
          assert_includes strategy.ancestors, Karafka::Pro::Processing::ConsumerGroups::Strategies::Dlq::Vp
        end
      end
    end

  strategies
    .reject { |strategy| strategy::FEATURES.include?(:virtual_partitions) }
    .each do |strategy|
      context "when having non-VP strategy: #{strategy}" do
        before { consumer.singleton_class.include(strategy) }

        it "expect not to have any VP related components" do
          strategy.ancestors.each do |ancestor|
            next if ancestor.to_s.end_with?("::Base")

            refute_includes ancestor::FEATURES, :virtual_partitions
            refute_includes ancestor.to_s, "::Vp"
          end
        end

        it "expect #handle_before_schedule_consume to never register virtual offsets groups" do
          consumer.send(:handle_before_schedule_consume)

          assert_nil coordinator.virtual_offset_manager
        end

        it "expect #handle_before_schedule_consume to not fail without virtual_offset_manager" do
          consumer.send(:handle_before_schedule_consume)
        end
      end
    end

  strategies
    .select { |strategy| strategy::FEATURES.include?(:long_running_job) }
    .each do |strategy|
      context "when having an LRJ strategy: #{strategy}" do
        let(:topic) do
          topic = build(:routing_topic)
          topic.virtual_partitions(partitioner: true) if strategy.to_s.include?("Vp")
          topic
        end

        before do
          consumer.singleton_class.include(strategy)
          client.stubs(:pause).with { |*args| client_pause_calls << args }
        end

        it "expect #handle_before_schedule_consume to invoke pause on a client" do
          consumer.send(:handle_before_schedule_consume)

          assert_equal 1, client_pause_calls.size
        end

        context "when running #eofed" do
          let(:max_pause) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default::MAX_PAUSE_TIME }
          let(:pause_tracker) { coordinator.pause_tracker }
          let(:eofed_action) { -> {} }
          let(:client_resume_calls) { [] }
          let(:consumer_class) do
            action = eofed_action

            ClassBuilder.inherit(Karafka::BaseConsumer) do
              define_method(:eofed) { instance_exec(&action) }
            end
          end

          def run_eofed
            consumer.on_eofed
            consumer.handle_after_eofed
          end

          before do
            coordinator.increment(:eofed)
            client.stubs(:resume).with { |*args| client_resume_calls << args }
          end

          it "expect to pause before scheduling and to resume after it" do
            consumer.on_before_schedule_eofed

            assert_equal [[topic.name, 0, nil, max_pause]], client_pause_calls
            assert_same false, pause_tracker.expired?
            assert_empty client_resume_calls
            assert_same false, coordinator.manual_pause?

            run_eofed

            assert_same false, pause_tracker.paused?
            assert_equal [[topic.name, 0]], client_resume_calls
            assert_same true, coordinator.skip_eof!
          end

          it "expect to report it" do
            events = []

            %w[consumer.before_schedule_eofed consumer.eof consumer.eofed].each do |name|
              Karafka.monitor.subscribe(name) { |event| events << [name, event[:caller]] }
            end

            consumer.on_before_schedule_eofed
            run_eofed

            assert_equal(
              [
                ["consumer.before_schedule_eofed", consumer],
                ["consumer.eof", consumer],
                ["consumer.eofed", consumer]
              ],
              events
            )
          end

          it "expect to pause once and to resume after the last of many jobs" do
            coordinator.increment(:eofed)
            2.times { consumer.on_before_schedule_eofed }

            assert_equal 1, client_pause_calls.size

            run_eofed

            assert_same false, pause_tracker.expired?
            assert_empty client_resume_calls

            run_eofed

            assert_same false, pause_tracker.paused?
            assert_equal [[topic.name, 0]], client_resume_calls
          end

          it "expect to ignore the pause and seek from before it" do
            coordinator.manual_pause
            coordinator.manual_seek
            consumer.on_before_schedule_eofed
            run_eofed

            assert_same false, pause_tracker.paused?
            assert_equal [[topic.name, 0]], client_resume_calls
            assert_same true, coordinator.skip_eof!
          end

          it "expect to keep a user pause that was already active" do
            pause_tracker.pause(50_000)
            coordinator.manual_pause
            consumer.on_before_schedule_eofed
            run_eofed

            assert_empty client_pause_calls
            assert_same false, pause_tracker.expired?
            assert_empty client_resume_calls
            assert_equal 50_000, pause_tracker.current_timeout
            assert_same false, coordinator.skip_eof!
          end

          it "expect to resume also when revoked, so a reclaimed partition is not paused forever" do
            consumer.on_before_schedule_eofed
            coordinator.revoke
            run_eofed

            assert_same false, pause_tracker.paused?
            assert_equal [[topic.name, 0]], client_resume_calls
          end

          context "when it raises" do
            let(:eofed_action) { -> { raise StandardError } }

            it "expect to report the error and resume" do
              errors = []
              Karafka.monitor.subscribe("error.occurred") { |event| errors << event[:type] }

              consumer.on_before_schedule_eofed
              run_eofed

              assert_equal %w[consumer.eofed.error], errors
              assert_same false, pause_tracker.paused?
              assert_equal [[topic.name, 0]], client_resume_calls
            end
          end

          context "when user pauses in it" do
            let(:eofed_action) { -> { pause(:consecutive, 50_000) } }

            it "expect to keep the user pause" do
              consumer.on_before_schedule_eofed
              run_eofed

              assert_same false, pause_tracker.expired?
              assert_empty client_resume_calls
              assert_equal 50_000, pause_tracker.current_timeout
              assert_same false, coordinator.skip_eof!
            end
          end

          it "expect not to resume before the job is released" do
            consumer.on_before_schedule_eofed
            consumer.on_eofed

            assert_empty client_resume_calls
            assert_same false, pause_tracker.expired?
          end

          it "expect to resume when the job is released without running it" do
            consumer.on_before_schedule_eofed
            consumer.handle_after_eofed

            assert_equal [[topic.name, 0]], client_resume_calls
            assert_same false, pause_tracker.paused?
          end

          it "expect not to resume a pause that #consume started meanwhile" do
            consumer.on_before_schedule_eofed
            pause_tracker.resume
            pause_tracker.pause(max_pause)
            run_eofed

            assert_empty client_resume_calls
            assert_same false, pause_tracker.expired?
            assert_same false, coordinator.skip_eof!
          end

          context "when user resumes in it" do
            let(:eofed_action) { -> { resume } }

            it "expect to keep the pause until the job is released" do
              consumer.on_before_schedule_eofed
              consumer.on_eofed

              assert_same false, pause_tracker.expired?
              assert_empty client_resume_calls

              consumer.handle_after_eofed

              assert_equal [[topic.name, 0]], client_resume_calls
              assert_same false, pause_tracker.paused?
            end
          end

          context "when user pauses and resumes in it" do
            let(:eofed_action) do
              lambda do
                pause(:consecutive, 50_000)
                resume
              end
            end

            it "expect to end the user pause" do
              consumer.on_before_schedule_eofed
              run_eofed

              assert_same true, pause_tracker.expired?
            end
          end

          { true => false, false => true }.each do |moved, skipped|
            context "when user seeks in it and the seek #{moved ? "moves" : "does not move"} the position" do
              let(:eofed_action) { -> { seek(0) } }

              before { client.stubs(:seek).returns(moved) }

              it "expect to resume and #{skipped ? "to skip" : "not to skip"} the next eof" do
                consumer.on_before_schedule_eofed
                run_eofed

                assert_same false, pause_tracker.paused?
                assert_equal [[topic.name, 0]], client_resume_calls
                assert_same skipped, coordinator.skip_eof!
              end
            end
          end
        end

        it "expect #pause to hold the pause tracker until the client pause lands" do
          steps = []
          client.stubs(:pause).with { |*| steps << :client_pause }
          coordinator.pause_tracker.stubs(:hold).with { |*| steps << :hold }.returns(nil)
          coordinator.pause_tracker.stubs(:pause).with { |*args| steps << [:pause, args] }.returns(nil)

          consumer.on_consume

          assert_equal [:hold, :client_pause, [:pause, [100]]], steps
        end

        context "when the client pause fails" do
          let(:pause_args) { [0, 2_000] }

          let(:client_error) { StandardError.new }

          before do
            coordinator.start(messages_batch)
            coordinator.increment(:consume)
            client.stubs(:pause).raises(client_error)
          end

          it "expect #pause to still pause the pause tracker and report the error" do
            errors = []
            Karafka.monitor.subscribe("error.occurred") { |event| errors << event }

            consumer.on_consume

            assert_same true, coordinator.pause_tracker.paused?
            assert_equal 2_000, coordinator.pause_tracker.current_timeout
            assert_equal 1, errors.size
            assert_same client_error, errors.last.payload[:error]
            assert_equal "consumer.consume.error", errors.last.payload[:type]
          end
        end
      end
    end

  strategies
    .reject { |strategy| strategy::FEATURES.include?(:long_running_job) }
    .each do |strategy|
      context "when having a non LRJ strategy: #{strategy}" do
        let(:topic) do
          topic = build(:routing_topic)
          topic.virtual_partitions(partitioner: true) if strategy.to_s.include?("Vp")
          topic
        end

        before do
          consumer.singleton_class.include(strategy)
          client.stubs(:pause).with { |*args| client_pause_calls << args }
        end

        it "expect #handle_before_schedule_consume to never invoke pause on a client" do
          consumer.send(:handle_before_schedule_consume)

          assert_equal [], client_pause_calls
        end

        it "expect #pause not to hold the pause tracker" do
          coordinator.pause_tracker.stubs(:hold).with { |*args| hold_calls << args }

          consumer.on_consume

          assert_equal [[topic.name, 0, 0, 100]], client_pause_calls
          assert_equal [], hold_calls
        end
      end
    end

  strategies.each do |strategy|
    context "when having strategy: #{strategy}" do
      before { consumer.singleton_class.include(strategy) }

      %i[pause resume seek revoked? retrying? attempt retry_after_pause].each do |method_name|
        it "expect ##{method_name} not to be public" do
          assert_same false, consumer.respond_to?(method_name)
          assert_same true, consumer.respond_to?(method_name, true)
        end
      end
    end
  end
end
