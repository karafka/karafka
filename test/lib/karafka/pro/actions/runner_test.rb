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
  let(:runner) { described_class.new(adapter: "spec", registry: registry) }

  let(:registry) { Karafka::Pro::Actions::Registry.new }
  let(:action) do
    Class.new(Karafka::Pro::Actions::Read) do
      action_name "spec"
      description "Spec action"
      sources :broker
      arg :name, type: :string, description: "Name", required: true
      arg :count, type: :integer, description: "Count"

      def call(name:, count: 1)
        { name: name, count: count }
      end
    end
  end

  before do
    Karafka::Pro::Actions.post_setup(Karafka::App.config)
    registry.add(action)
  end

  context "when the action succeeds" do
    let(:result) { runner.call("spec", { "name" => "x", "count" => 2 }).to_h }

    it { assert_same true, result[:ok] }
    it { assert_equal({ name: "x", count: 2 }, result[:data]) }
    it { assert_equal ["broker"], result[:meta][:sources] }
    it { assert_kind_of Integer, result[:meta][:query_time_ms] }
  end

  context "when the action is paginated" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"
        paginated

        def call(page: nil, per_page: nil)
          paginate((1..5).to_a, page: page, per_page: per_page)
        end
      end
    end

    it "expect to move pagination details to meta" do
      result = runner.call("spec", { page: 2, per_page: 2 }).to_h

      assert_equal [3, 4], result[:data]
      assert_equal({ page: 2, per_page: 2, has_more: true }, result[:meta].slice(:page, :per_page, :has_more))
    end

    it "expect to report the last page" do
      result = runner.call("spec", { page: 3, per_page: 2 }).to_h

      assert_equal [5], result[:data]
      assert_same false, result[:meta][:has_more]
    end

    it "expect no more pages when the last page is full" do
      result = runner.call("spec", { per_page: 5 }).to_h

      assert_equal [1, 2, 3, 4, 5], result[:data]
      assert_same false, result[:meta][:has_more]
    end

    it "expect more pages when one row is left" do
      assert_same true, runner.call("spec", { per_page: 4 }).to_h[:meta][:has_more]
    end

    it "expect to return no rows past the last page" do
      assert_empty runner.call("spec", { page: 9 }).to_h[:data]
    end

    it "expect to reject a page size above the limit" do
      assert_equal({ errors: { per_page: "must be between 1 and 1000" } }, runner.call("spec", { per_page: 1_001 }).to_h[:details])
    end

    it "expect to reject a page below one" do
      assert_equal "invalid_args", runner.call("spec", { page: 0 }).error
    end
  end

  context "when a regexp argument is not a valid regular expression" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"
        arg :pattern, type: :regexp, description: "Pattern"

        def call(pattern:)
          pattern
        end
      end
    end

    it { assert_equal({ errors: { pattern: "has a wrong type or format" } }, runner.call("spec", { pattern: "(" }).to_h[:details]) }
    it { assert_equal "^a", runner.call("spec", { pattern: "^a" }).to_h[:data] }
    it { assert_equal({ type: "string", format: "regex" }, action.schema[:properties]["pattern"].slice(:type, :format)) }
  end

  context "when the action is unknown" do
    before { registry.add(Class.new(Karafka::Pro::Actions::Read) { action_name "another" }) }

    let(:result) { runner.call("delete").to_h }

    it { assert_same false, result[:ok] }
    it { assert_equal "unknown_action", result[:error] }
    it { assert_equal({ action: "delete", available_actions: %w[another spec] }, result[:details]) }
  end

  context "when the name of an unknown action is not valid UTF-8" do
    it { assert_equal "\uFFFDx", runner.call("\xFFx".b).to_h[:details][:action] }
  end

  context "when a required argument is missing" do
    it { assert_equal({ errors: { name: "must be present" } }, runner.call("spec").to_h[:details]) }
  end

  context "when an argument is not declared" do
    it "expect to name the unknown argument" do
      assert_equal({ errors: { other: "is not an argument of this action" } }, runner.call("spec", { name: "x", other: 1 }).to_h[:details])
    end
  end

  context "when an argument has a wrong type" do
    it "expect to report the wrong type" do
      assert_equal({ errors: { count: "has a wrong type or format" } }, runner.call("spec", { name: "x", count: "2" }).to_h[:details])
    end
  end

  context "when an integer argument is out of its declared range" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"
        arg :count, type: :integer, description: "Count", minimum: 1, maximum: 3

        def call(count:)
          count
        end
      end
    end

    it { assert_equal({ errors: { count: "must be between 1 and 3" } }, runner.call("spec", { count: 0 }).to_h[:details]) }
    it { assert_equal "invalid_args", runner.call("spec", { count: 4 }).error }
    it { assert_equal 3, runner.call("spec", { count: 3 }).to_h[:data] }
    it { assert_equal({ minimum: 1, maximum: 3 }, action.schema[:properties]["count"].slice(:minimum, :maximum)) }
  end

  context "when fields are selected" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"
        returns :name, :size, configs: %i[name value default]
        paginated

        def call(page: nil, per_page: nil)
          paginate(
            [{ name: "a", size: 1, configs: [{ name: "x", value: 1, default: true }] }],
            page: page,
            per_page: per_page
          )
        end
      end
    end

    it "expect to return only the selected fields of each row" do
      assert_equal [{ name: "a", size: 1 }], runner.call("spec", { fields: "name, size" }).to_h[:data]
    end

    it "expect to select nested fields with dots" do
      assert_equal [{ name: "a", configs: [{ name: "x", value: 1 }] }], runner.call("spec", { fields: "name,configs.name,configs.value" }).to_h[:data]
    end

    it "expect to reject unknown fields with the valid ones" do
      result = runner.call("spec", { fields: "name,other" }).to_h

      assert_equal "invalid_args", result[:error]
      assert_equal(
        { errors: { fields: "must be one or more of: name, size, configs, configs.name, configs.value, configs.default" } },
        result[:details]
      )
    end

    it "expect to reject unknown fields also when there are no rows" do
      result = runner.call("spec", { fields: "other", page: 2 }).to_h

      assert_equal "invalid_args", result[:error]
    end

    ["configs,configs.name", "configs.name,configs"].each do |fields|
      it "expect to return the whole field for #{fields}" do
        assert_equal [{ configs: [{ name: "x", value: 1, default: true }] }], runner.call("spec", { fields: fields }).to_h[:data]
      end
    end

    it "expect to keep pagination details" do
      assert_equal({ page: 1 }, runner.call("spec", { fields: "name", per_page: 1 }).to_h[:meta].slice(:page))
    end
  end

  context "when the action returns meta details" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"

        def call
          Karafka::Pro::Actions::Base::Output.new([1], { high_watermark: 5 })
        end
      end
    end

    it "expect to merge them into the envelope meta" do
      result = runner.call("spec").to_h

      assert_equal [1], result[:data]
      assert_equal %i[sources query_time_ms high_watermark], result[:meta].keys
      assert_equal 5, result[:meta][:high_watermark]
    end
  end

  context "when the action fails" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"

        def call
          raise StandardError, "a" * 1_000
        end
      end
    end

    let(:result) { runner.call("spec").to_h }

    it { assert_equal "failed", result[:error] }
    it { assert_equal "StandardError", result[:details][:class] }
    it { assert_equal 500, result[:details][:message].size }

    it "expect to report the error on error.occurred" do
      errors = []
      listener = ->(event) { errors << event }
      Karafka.monitor.subscribe("error.occurred", &listener)

      result

      assert_equal 1, errors.size
      assert_equal "action.execute.error", errors.first[:type]
      assert_equal "spec", errors.first[:action]
      assert_kind_of StandardError, errors.first[:error]
    ensure
      Karafka.monitor.unsubscribe(listener)
    end
  end

  context "when the error message is not valid UTF-8" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"

        def call
          raise StandardError, "\xFFż".b
        end
      end
    end

    it { assert_equal "\uFFFDż", runner.call("spec").to_h[:details][:message] }
  end

  context "when the action raises not found" do
    let(:action) do
      Class.new(Karafka::Pro::Actions::Read) do
        action_name "spec"

        def call
          raise Karafka::Pro::Actions::Errors::NotFoundError, "topic"
        end
      end
    end

    it { assert_equal({ error: "not_found", details: { value: "topic" } }, runner.call("spec").to_h.slice(:error, :details)) }
  end

  context "when instrumenting" do
    let(:events) { [] }

    before do
      Karafka.monitor.subscribe("action.executed") { |event| events << event }
    end

    after { Karafka.monitor.notifications_bus.clear("action.executed") }

    it "expect to publish the execution with its result" do
      result = runner.call("spec", { name: "x" })

      assert_equal 1, events.size
      assert_equal "spec", events.first[:action]
      assert_equal({ name: "x" }, events.first[:args])
      assert_equal "spec", events.first[:adapter]
      assert_equal result, events.first[:result]
      assert_kind_of Numeric, events.first[:time]
    end
  end
end
