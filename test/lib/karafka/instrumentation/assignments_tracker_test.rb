# frozen_string_literal: true

describe_current do
  let(:tracker) { described_class.instance }

  let(:subscription_group1) { build(:routing_subscription_group) }
  let(:topic1) { subscription_group1.topics.first }
  let(:subscription_group2) { build(:routing_subscription_group) }
  let(:topic2) { subscription_group2.topics.first }

  after { tracker.clear }

  it { assert_equal({}, tracker.current) }

  let(:assign_event) do
    tpl = Rdkafka::Consumer::TopicPartitionList.new
    tpl.add_topic(topic1.name, [0, 1, 2])

    {
      subscription_group: subscription_group1,
      tpl: tpl
    }
  end

  describe "events naming" do
    it "expect to match correct methods" do
      assert_same true, NotificationsChecker.valid?(tracker)
    end
  end

  context "when we receive an assignment" do
    before { tracker.on_rebalance_partitions_assigned(assign_event) }

    it { assert_predicate tracker.current, :frozen? }
    it { assert_equal [0, 1, 2], tracker.current[topic1] }

    context "when we clear" do
      before { tracker.clear }

      it { assert_equal({}, tracker.current) }
    end

    context "when we reset given subscription group" do
      before do
        assign_event2 = assign_event.dup
        assign_event2[:subscription_group] = subscription_group2
        tracker.on_rebalance_partitions_assigned(assign_event2)
        tracker.on_client_reset(assign_event2)
      end

      it { assert_same true, tracker.current.key?(topic1) }
      it { assert_same false, tracker.current.key?(topic2) }
    end
  end

  context "when an eager assign replaces the previous one without a revoke" do
    let(:callback) do
      Karafka::Instrumentation::Callbacks::ConsumerGroups::Rebalance.new(
        subscription_group1,
        SecureRandom.hex(6)
      )
    end

    let(:replacing_tpl) do
      tpl = Rdkafka::Consumer::TopicPartitionList.new
      tpl.add_topic(topic1.name, [3, 4, 5])
      tpl
    end

    before do
      Karafka.monitor.subscribe(tracker)

      tpl = Rdkafka::Consumer::TopicPartitionList.new
      tpl.add_topic(topic1.name, [2, 3])

      [tpl, replacing_tpl].each do |list|
        callback.on_partitions_assign(list)
        callback.on_partitions_assigned(list)
      end
    end

    it { assert_equal({ topic1 => [3, 4, 5] }, tracker.current) }

    context "when a regular revoke follows" do
      before { callback.on_partitions_revoked(replacing_tpl) }

      it { assert_equal({}, tracker.current) }
    end
  end

  context "when we got and lost assignment" do
    before do
      tracker.on_rebalance_partitions_assigned(assign_event)
      tracker.on_rebalance_partitions_revoked(assign_event)
    end

    it { assert_equal({}, tracker.current) }
  end

  context "when we got assignment and lost part of it" do
    before do
      tracker.on_rebalance_partitions_assigned(assign_event)
      assign_event[:tpl].to_h.values.first.pop
      tracker.on_rebalance_partitions_revoked(assign_event)
    end

    it { assert_equal [2], tracker.current.values.first }
  end

  describe "#on_rebalance_partitions_revoked" do
    def tpl_for(name, partitions)
      Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic(name, partitions) }
    end

    def assign_for(group, list)
      Karafka::Core::Monitoring::Event.new(
        "rebalance.partitions_assigned",
        subscription_group: group,
        subscription_group_id: group.id,
        tpl: list
      )
    end

    def revoke_for(group, list)
      Karafka::Core::Monitoring::Event.new(
        "rebalance.partitions_revoked",
        subscription_group: group,
        subscription_group_id: group.id,
        tpl: list
      )
    end

    context "when a revoke removes some but not all partitions of a topic" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_for(subscription_group1, tpl_for(topic1.name, [2, 0, 1])))
        tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, tpl_for(topic1.name, [0])))
      end

      it "expect to keep the remaining partitions sorted" do
        assert_equal [1, 2], tracker.current[topic1]
      end
    end

    context "when a revoke removes the last partitions of a topic" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_for(subscription_group1, tpl_for(topic1.name, [3, 4])))
        tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, tpl_for(topic1.name, [3])))
        tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, tpl_for(topic1.name, [4])))
      end

      it "expect to drop the topic once no partitions are left" do
        assert_equal({}, tracker.current)
      end
    end

    context "when a revoke lists a partition that is not held" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_for(subscription_group1, tpl_for(topic1.name, [1, 2])))
        tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, tpl_for(topic1.name, [7])))
      end

      it "expect to keep the held partitions" do
        assert_equal [1, 2], tracker.current[topic1]
      end
    end

    context "when a revoke repeats one that already emptied the topic" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_for(subscription_group1, tpl_for(topic1.name, [1, 2])))
        tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, tpl_for(topic1.name, [1, 2])))
        tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, tpl_for(topic1.name, [1, 2])))
      end

      it "expect to stay empty" do
        assert_equal({}, tracker.current)
      end
    end

    context "when a full revoke of one subscription group runs while another holds partitions" do
      before do
        # Both groups hold the same topic name and the same partition numbers: the tracker keys
        # assignments by the routing topic object, so revoking one group must not touch the other.
        tracker.on_rebalance_partitions_assigned(assign_for(subscription_group1, tpl_for(topic1.name, [1, 2])))
        tracker.on_rebalance_partitions_assigned(assign_for(subscription_group2, tpl_for(topic2.name, [1, 2])))
        tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, tpl_for(topic1.name, [1, 2])))
      end

      it "expect to drop the revoked topic and keep the other subscription group partitions" do
        assert_same false, tracker.current.key?(topic1)
        assert_equal [1, 2], tracker.current[topic2]
      end
    end

    context "when one revoke event covers several topics" do
      let(:group) do
        topics = %w[ra rb rc rd].map { |name| build(:routing_topic, name: name) }
        build(:routing_subscription_group, topics: Karafka::Routing::Topics.new(topics))
      end

      before do
        list = Rdkafka::Consumer::TopicPartitionList.new
        list.add_topic("ra", [0, 1])
        list.add_topic("rb", [0, 1])
        list.add_topic("rc", [0, 1, 2])
        list.add_topic("rd", [0, 1])
        tracker.on_rebalance_partitions_assigned(assign_for(group, list))
      end

      it "expect to apply every topic of the event and drop the emptied ones" do
        # one event revokes rc and ra in full and rb in part, in an unsorted order
        list = Rdkafka::Consumer::TopicPartitionList.new
        list.add_topic("rc", [0, 1, 2])
        list.add_topic("ra", [0, 1])
        list.add_topic("rb", [0])
        tracker.on_rebalance_partitions_revoked(revoke_for(group, list))

        assert_equal(
          { group.topics.find("rb") => [1], group.topics.find("rd") => [0, 1] },
          tracker.current
        )
      end
    end

    context "when a revoke raises on an unknown topic after emptying an earlier one" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_for(subscription_group1, tpl_for(topic1.name, [1, 2])))
      end

      it "expect to drop the emptied topic before the raise" do
        list = Rdkafka::Consumer::TopicPartitionList.new
        list.add_topic(topic1.name, [1, 2])
        list.add_topic("not-in-routing", [0])

        assert_raises(Karafka::Errors::TopicNotFoundError) do
          tracker.on_rebalance_partitions_revoked(revoke_for(subscription_group1, list))
        end

        assert_equal({}, tracker.current)
      end
    end
  end

  describe "#on_client_events_poll" do
    let(:client) do
      stub(assignment_lost?: false)
        .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
    end

    let(:events_poll_event) do
      {
        caller: client,
        subscription_group: subscription_group1
      }
    end

    context "when assignment was not lost" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.on_client_events_poll(events_poll_event)
      end

      it "expect not to clear any assignments" do
        assert_equal [0, 1, 2], tracker.current[topic1]
      end
    end

    context "when assignment was lost" do
      before do
        client.stubs(:assignment_lost?).returns(true)
        tracker.on_rebalance_partitions_assigned(assign_event)
      end

      context "with single subscription group" do
        before { tracker.on_client_events_poll(events_poll_event) }

        it "expect to clear assignments for the subscription group" do
          assert_equal({}, tracker.current)
        end
      end

      context "with multiple subscription groups" do
        let(:client2) do
          stub(assignment_lost?: false)
            .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
        end

        let(:events_poll_event2) do
          {
            caller: client2,
            subscription_group: subscription_group2
          }
        end

        before do
          # Assign to both subscription groups
          assign_event2 = assign_event.dup
          assign_event2[:subscription_group] = subscription_group2
          tracker.on_rebalance_partitions_assigned(assign_event2)

          # Only subscription_group1 loses assignment
          tracker.on_client_events_poll(events_poll_event)
        end

        it "expect to only clear assignments for the affected subscription group" do
          assert_same false, tracker.current.key?(topic1)
          assert_same true, tracker.current.key?(topic2)
          assert_equal [0, 1, 2], tracker.current[topic2]
        end
      end
    end

    context "when called multiple times with no assignment loss" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to be safe to call repeatedly without side effects" do
        10.times { tracker.on_client_events_poll(events_poll_event) }
        assert_equal [0, 1, 2], tracker.current[topic1]
      end
    end
  end

  describe "#generation" do
    context "when topic-partition was never assigned" do
      it { assert_equal 0, tracker.generation(topic1, 0) }
    end

    context "when first assignment occurs" do
      before { tracker.on_rebalance_partitions_assigned(assign_event) }

      it { assert_equal 1, tracker.generation(topic1, 0) }
      it { assert_equal 1, tracker.generation(topic1, 1) }
      it { assert_equal 1, tracker.generation(topic1, 2) }
    end

    context "when revocation occurs" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.on_rebalance_partitions_revoked(assign_event)
      end

      it "expect not to change generation" do
        assert_equal 1, tracker.generation(topic1, 0)
      end
    end

    context "when reassignment after revocation occurs" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.on_rebalance_partitions_revoked(assign_event)
        tracker.on_rebalance_partitions_assigned(assign_event)
      end

      it { assert_equal 2, tracker.generation(topic1, 0) }
      it { assert_equal 2, tracker.generation(topic1, 1) }
    end

    context "when multiple assign/revoke cycles occur" do
      before do
        5.times do
          tracker.on_rebalance_partitions_assigned(assign_event)
          tracker.on_rebalance_partitions_revoked(assign_event)
        end
      end

      it { assert_equal 5, tracker.generation(topic1, 0) }
    end

    context "when client reset occurs" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.on_client_reset(assign_event)
      end

      it "expect not to reset generations" do
        assert_equal 1, tracker.generation(topic1, 0)
      end
    end

    context "when assignment loss via events_poll occurs" do
      let(:client) do
        stub(assignment_lost?: true)
          .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
      end

      let(:events_poll_event) do
        {
          caller: client,
          subscription_group: subscription_group1
        }
      end

      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.on_client_events_poll(events_poll_event)
      end

      it "expect not to reset generations" do
        assert_equal 1, tracker.generation(topic1, 0)
      end
    end

    context "when multiple subscription groups have independent generations" do
      let(:assign_event2) do
        tpl = Rdkafka::Consumer::TopicPartitionList.new
        tpl.add_topic(topic2.name, [0, 1])

        {
          subscription_group: subscription_group2,
          tpl: tpl
        }
      end

      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.on_rebalance_partitions_assigned(assign_event2)
        tracker.on_rebalance_partitions_revoked(assign_event)
        tracker.on_rebalance_partitions_assigned(assign_event)
      end

      it { assert_equal 2, tracker.generation(topic1, 0) }
      it { assert_equal 1, tracker.generation(topic2, 0) }
    end
  end

  describe "#generations" do
    context "when no assignments exist" do
      it { assert_equal({}, tracker.generations) }
    end

    context "when assignments exist" do
      before { tracker.on_rebalance_partitions_assigned(assign_event) }

      it "expect to return correct structure" do
        gens = tracker.generations
        assert_equal({ 0 => 1, 1 => 1, 2 => 1 }, gens[topic1])
      end
    end

    context "when partitions have been revoked" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.on_rebalance_partitions_revoked(assign_event)
      end

      it "expect to still include revoked partitions" do
        gens = tracker.generations
        assert_equal({ 0 => 1, 1 => 1, 2 => 1 }, gens[topic1])
      end
    end

    it "expect to return frozen deep copy" do
      tracker.on_rebalance_partitions_assigned(assign_event)
      gens = tracker.generations
      assert_predicate gens, :frozen?
      assert_predicate gens[topic1], :frozen?
    end

    it "expect a returned snapshot not to change on later assignments" do
      tracker.on_rebalance_partitions_assigned(assign_event)
      gens = tracker.generations
      tracker.on_rebalance_partitions_assigned(assign_event)

      assert_equal({ 0 => 1, 1 => 1, 2 => 1 }, gens[topic1])
      assert_equal({ 0 => 2, 1 => 2, 2 => 2 }, tracker.generations[topic1])
    end

    context "when an assignment is in progress" do
      let(:entered) { Queue.new }
      let(:release) { Queue.new }

      before do
        topics = subscription_group1.topics
        original_find = topics.method(:find)
        entered_queue = entered
        release_queue = release

        topics.define_singleton_method(:find) do |*args, &block|
          entered_queue << true
          release_queue.pop
          original_find.call(*args, &block)
        end
      end

      it "expect to wait for it and return its result" do
        # Built here, so the threads below do not race on the lazy definitions
        event = assign_event
        expected_topic = topic1
        current_tracker = tracker

        writer = Thread.new { current_tracker.on_rebalance_partitions_assigned(event) }
        entered.pop

        begin
          reader = Thread.new { current_tracker.generations }
          sleep(0.01) until reader.status != "run"

          assert_predicate reader, :alive?
        ensure
          release << true
          writer.join
        end

        assert_equal({ 0 => 1, 1 => 1, 2 => 1 }, reader.value[expected_topic])
      end
    end

    context "when clear is called" do
      before do
        tracker.on_rebalance_partitions_assigned(assign_event)
        tracker.clear
      end

      it { assert_equal({}, tracker.generations) }
    end
  end

  describe "class-level delegation" do
    before { tracker.on_rebalance_partitions_assigned(assign_event) }

    it "expect .current to delegate to instance" do
      assert_equal tracker.current, described_class.current
    end

    it "expect .generations to delegate to instance" do
      assert_equal tracker.generations, described_class.generations
    end

    it "expect .generation to delegate to instance" do
      assert_equal tracker.generation(topic1, 0), described_class.generation(topic1, 0)
    end
  end

  describe "generations bounding (so the map cannot grow without bound)" do
    # Each subscription group carries its own distinct topic object, so assigning N of them adds N
    # distinct keys to @generations - mirroring how pattern subscriptions inject a new topic per
    # discovered name.
    let(:groups) { Array.new(5) { build(:routing_subscription_group) } }
    let(:original_limit) { described_class::GENERATIONS_TOPICS_LIMIT }

    def assign(group)
      tpl = Rdkafka::Consumer::TopicPartitionList.new
      tpl.add_topic(group.topics.first.name, [0])
      tracker.on_rebalance_partitions_assigned(subscription_group: group, tpl: tpl)
    end

    def replace_limit(value)
      described_class.class_eval { remove_const(:GENERATIONS_TOPICS_LIMIT) }
      described_class.const_set(:GENERATIONS_TOPICS_LIMIT, value)
    end

    before do
      original_limit
      replace_limit(3)
    end

    after { replace_limit(original_limit) }

    context "when more topics than the limit are assigned" do
      before { groups.each { |group| assign(group) } }

      it "expect to retain only the most-recently-assigned topics up to the limit" do
        assert_equal 3, tracker.generations.size
        assert_equal groups.last(3).map { |group| group.topics.first }, tracker.generations.keys
      end
    end

    context "when an older topic is reassigned before the limit is exceeded" do
      before do
        assign(groups[0])
        assign(groups[1])
        assign(groups[2])
        # Re-touch the oldest topic - it must now count as most-recently-used...
        assign(groups[0])
        # ...so this assignment evicts groups[1] (the real least-recently-used), not groups[0]
        assign(groups[3])
      end

      it "expect to evict by least-recently-assigned, not insertion order" do
        assert_equal 3, tracker.generations.size
        assert_same true, tracker.generations.key?(groups[0].topics.first)
        assert_same false, tracker.generations.key?(groups[1].topics.first)
      end

      it "expect the survived reassigned topic to keep its incremented generation" do
        assert_equal 2, tracker.generation(groups[0].topics.first, 0)
      end
    end
  end

  describe "#inspect" do
    let(:subscription_group) { build(:routing_subscription_group) }
    let(:topic) { subscription_group.topics.first }

    let(:assign_event) do
      tpl = Rdkafka::Consumer::TopicPartitionList.new
      tpl.add_topic(topic.name, [0, 1, 2])
      { subscription_group: subscription_group, tpl: tpl }
    end

    context "when tracker has no assignments" do
      it "expect to show empty assignments" do
        assert_includes tracker.inspect, "assignments={}"
      end
    end

    context "when tracker has assignments" do
      before { tracker.on_rebalance_partitions_assigned(assign_event) }

      it "expect to show current assignments with topic names" do
        result = tracker.inspect

        assert_includes result, "assignments="
        assert_includes result, topic.name
        assert_includes result, "[0, 1, 2]"
      end
    end

    context "when mutex is locked" do
      it "expect to show busy status without blocking" do
        tracker.instance_variable_get(:@mutex).lock

        begin
          assert_includes tracker.inspect, "busy"
        ensure
          tracker.instance_variable_get(:@mutex).unlock
        end
      end
    end

    context "with concurrent access" do
      it "expect to handle concurrent inspect and assignment changes safely" do
        errors = []
        inspecting = true
        # Built here, so the threads below do not race on the lazy definitions
        event = assign_event
        current_tracker = tracker

        modifier = Thread.new do
          while inspecting
            current_tracker.on_rebalance_partitions_assigned(event)
            current_tracker.clear
          end
        rescue => e
          errors << e
        end

        inspector = Thread.new do
          1_000_000.times { current_tracker.inspect }
        rescue => e
          errors << e
        ensure
          inspecting = false
        end

        [modifier, inspector].each(&:join)

        assert_empty errors
      end
    end

    context "with concurrent generation reads" do
      it "expect to handle concurrent generation reads during assignment mutations safely" do
        errors = []
        reading = true
        # Built here, so the threads below do not race on the lazy definitions
        event = assign_event
        read_topic = topic1
        current_tracker = tracker

        modifier = Thread.new do
          while reading
            current_tracker.on_rebalance_partitions_assigned(event)
            current_tracker.on_rebalance_partitions_revoked(event)
          end
        rescue => e
          errors << e
        end

        reader = Thread.new do
          1_000_000.times do
            current_tracker.generations
            current_tracker.generation(read_topic, 0)
          end
        rescue => e
          errors << e
        ensure
          reading = false
        end

        [modifier, reader].each(&:join)

        assert_empty errors
      end
    end
  end
end
