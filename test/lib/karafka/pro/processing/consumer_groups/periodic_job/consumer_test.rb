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
  let(:handle_before_schedule_tick_calls) { [] }
  let(:handle_tick_calls) { [] }
  let(:instrument_calls) { [] }

  let(:consumer_class) do
    Class.new(Karafka::BaseConsumer) do
      include Karafka::Pro::Processing::ConsumerGroups::PeriodicJob::Consumer
    end
  end

  context "when the consumer class does not define a #tick method" do
    it "defines an empty #tick method upon inclusion of the module" do
      consumer_instance = consumer_class.new
      consumer_instance.tick
    end
  end

  context "when the consumer class already defines a #tick method" do
    let(:consumer_class_with_tick) do
      klass = Class.new(Karafka::BaseConsumer) do
        def tick
          :existing_tick
        end
      end

      klass.include(Karafka::Pro::Processing::ConsumerGroups::PeriodicJob::Consumer)

      klass
    end

    it "does not override the existing #tick method" do
      consumer_instance = consumer_class_with_tick.new
      assert_equal :existing_tick, consumer_instance.tick
    end
  end

  describe "#on_before_schedule_tick" do
    it "calls handle_before_schedule_tick" do
      consumer_instance = consumer_class.new
      consumer_instance.stubs(:handle_before_schedule_tick).with { |*args| handle_before_schedule_tick_calls << args }

      consumer_instance.on_before_schedule_tick

      assert_equal 1, handle_before_schedule_tick_calls.size
    end
  end

  describe "#on_tick" do
    let(:error) { StandardError.new("tick error") }

    it "calls handle_tick" do
      consumer_instance = consumer_class.new
      consumer_instance.stubs(:handle_tick).with { |*args| handle_tick_calls << args }

      consumer_instance.on_tick

      assert_equal 1, handle_tick_calls.size
    end

    it "rescues from StandardError and instruments error" do
      consumer_instance = consumer_class.new
      consumer_instance.stubs(:handle_tick).with { |*args| handle_tick_calls << args }.raises(error)
      Karafka.monitor.stubs(:instrument).with { |*args| instrument_calls << args }

      consumer_instance.on_tick
      assert_equal [["error.occurred", { error: error,
                                         caller: consumer_instance,
                                         type: "consumer.tick.error" }]], instrument_calls
    end
  end
end
