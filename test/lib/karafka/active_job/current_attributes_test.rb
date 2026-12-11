# frozen_string_literal: true

require "karafka/active_job/current_attributes"

module Karafka
  class CurrentAttrTest < ActiveSupport::CurrentAttributes # :nodoc:
    attribute :user_id
  end

  class CurrentAttrSecondTest < ActiveSupport::CurrentAttributes # :nodoc:
    attribute :tenant, :account
    attribute "region"

    def account=(value)
      super
      raise StandardError if value == "failing"
    end
  end
end

describe_current do
  before { described_class.persist("Karafka::CurrentAttrTest") }

  after do
    Karafka::ActiveJob::Dispatcher._cattr_klasses.clear
    Karafka::ActiveJob::Consumer._cattr_klasses.clear
  end

  context "when dispatching jobs" do
    let(:dispatcher) { Karafka::ActiveJob::Dispatcher.new }

    let(:job_class) do
      Class.new(ActiveJob::Base) do
        extend Karafka::ActiveJob::JobExtensions
      end
    end

    describe "#dispatch" do
      let(:job) { job_class.new }

      it "expect to serialize current attributes as part of the job" do
        Karafka.producer.expects(:produce_async).with(has_entries(topic: job.queue_name))

        with_context(:user_id, 1) do
          dispatcher.dispatch(job)
        end
      end
    end

    describe "#dispatch_many" do
      let(:jobs) { [job_class.new, job_class.new] }
      let(:jobs_topics) { [jobs[0].queue_name, jobs[1].queue_name] }

      it "expect to serialize current attributes as part of the jobs" do
        topics = jobs_topics

        # Mocha matchers do not reach into arrays, so the topic of each message is checked here
        Karafka.producer.expects(:produce_many_async).with do |messages|
          messages.map { |dispatched| dispatched[:topic] } == topics
        end

        with_context(:user_id, 1) do
          dispatcher.dispatch_many(jobs)
        end
      end
    end
  end

  context "when consuming jobs" do
    let(:consumer) do
      consumer = Karafka::ActiveJob::Consumer.new
      consumer.client = client
      consumer.coordinator = coordinator
      consumer.singleton_class.include Karafka::Processing::ConsumerGroups::Strategies::Default
      consumer
    end

    let(:client) do
      stub(pause: true).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
    end

    let(:coordinator) { build(:processing_coordinator, seek_offset: 0) }
    # Minitest reserves `message`
    let(:job_message) { build(:messages_message, raw_payload: payload.merge(cattrs).to_json) }
    let(:payload) { { "foo" => "bar" } }
    let(:cattrs) { { "cattr_0" => { "user_id" => 1 } } }

    before do
      Karafka::App.stubs(:stopping?).returns(false)

      client.stubs(:mark_as_consumed).with(job_message)
      client.stubs(:assignment_lost?).returns(false)

      consumer.messages = [job_message]
    end

    context "when attribute writers are stubbed" do
      before do
        ActiveJob::Base.stubs(:execute).with(payload)
        Karafka::CurrentAttrTest.stubs(:user_id=).with(1)
      end

      it "expect to set current attributes before running the job" do
        Karafka::CurrentAttrTest.expects(:user_id=).with(1)

        consumer.consume
      end

      context "when the job raises" do
        before do
          ActiveJob::Base.stubs(:execute).raises(StandardError)
        end

        it "expect to reset current attributes despite the error so they do not leak" do
          Karafka::CurrentAttrTest.expects(:reset).at_least_once

          assert_raises(StandardError) { consumer.consume }
        end
      end
    end

    context "when restoring attributes of several classes" do
      let(:executed) { [] }

      before do
        described_class.persist("Karafka::CurrentAttrSecondTest")

        executed_jobs = executed

        # Mocha stubs take no implementation block, so the matcher block records what the job sees
        ActiveJob::Base.stubs(:execute).with do |*|
          executed_jobs << [
            Karafka::CurrentAttrTest.user_id,
            Karafka::CurrentAttrSecondTest.tenant,
            Karafka::CurrentAttrSecondTest.account,
            Karafka::CurrentAttrSecondTest.region
          ]

          true
        end
      end

      context "when all attributes are declared" do
        let(:cattrs) do
          {
            "cattr_0" => { "user_id" => 1 },
            "cattr_1" => { "tenant" => "t1", "account" => "a1", "region" => "eu" }
          }
        end

        it "expect to set them for the job and reset them afterwards" do
          consumer.consume

          assert_equal [[1, "t1", "a1", "eu"]], executed
          assert_nil Karafka::CurrentAttrTest.user_id
          assert_nil Karafka::CurrentAttrSecondTest.tenant
          assert_nil Karafka::CurrentAttrSecondTest.region
        end
      end

      context "when one of the attributes is not declared" do
        let(:cattrs) { { "cattr_0" => { "user_id" => 1, "nope" => 2 } } }

        it "expect to skip it, run the job and leave no values behind" do
          consumer.consume

          assert_equal [[1, nil, nil, nil]], executed
          assert_nil Karafka::CurrentAttrTest.user_id
        end
      end

      context "when a key names a class level writer that is not an attribute" do
        let(:cattrs) { { "cattr_0" => { "defaults" => { "user_id" => 1 } } } }

        it "expect to skip it and not change the class" do
          defaults = Karafka::CurrentAttrTest.defaults

          consumer.consume

          assert_equal [[nil, nil, nil, nil]], executed
          assert_same defaults, Karafka::CurrentAttrTest.defaults
        end
      end

      context "when attributes are given as pairs instead of a hash" do
        let(:cattrs) { { "cattr_0" => [["user_id", 1], ["nope", 2]] } }

        it "expect to raise and leave no values behind" do
          assert_raises(Karafka::Errors::InvalidConfigurationError) { consumer.consume }
          assert_empty executed
          assert_nil Karafka::CurrentAttrTest.user_id
        end
      end

      ["x", nil].each do |attributes|
        context "when attributes are #{attributes.inspect}" do
          let(:cattrs) { { "cattr_0" => attributes } }

          it "expect to raise" do
            assert_raises(Karafka::Errors::InvalidConfigurationError) { consumer.consume }
            assert_empty executed
          end
        end
      end

      context "when a declared writer raises after setting the value" do
        let(:cattrs) do
          {
            "cattr_0" => { "user_id" => 1 },
            "cattr_1" => { "tenant" => "t1", "account" => "failing" }
          }
        end

        it "expect to reset all classes" do
          assert_raises(StandardError) { consumer.consume }
          assert_empty executed
          assert_nil Karafka::CurrentAttrTest.user_id
          assert_nil Karafka::CurrentAttrSecondTest.tenant
          assert_nil Karafka::CurrentAttrSecondTest.account
        end
      end

      context "when a second class has an undeclared attribute" do
        let(:cattrs) do
          {
            "cattr_0" => { "user_id" => 1 },
            "cattr_1" => { "tenant" => "t1", "nope" => 2 }
          }
        end

        it "expect to skip it, run the job and reset all classes" do
          consumer.consume

          assert_equal [[1, "t1", nil, nil]], executed
          assert_nil Karafka::CurrentAttrTest.user_id
          assert_nil Karafka::CurrentAttrSecondTest.tenant
        end
      end
    end
  end

  private

  def with_context(attr, value)
    Karafka::CurrentAttrTest.send("#{attr}=", value)
    yield
  ensure
    # Rails 8.1 renamed reset_all to clear_all, support both for backward compatibility
    if Karafka::CurrentAttrTest.respond_to?(:clear_all)
      Karafka::CurrentAttrTest.clear_all
    else
      Karafka::CurrentAttrTest.reset_all
    end
  end
end
