# frozen_string_literal: true

describe_current do
  # Polls the given block until it returns a collection of exactly `expected_size` entries or
  # until the timeout elapses (~5s). ACL creates/deletes propagate asynchronously in the broker,
  # so a query issued right after a mutation can transiently return a stale count on slower CI
  # machines. Returns the last result so callers can still assert on its contents.
  def await_acl_count(expected_size)
    result = nil

    50.times do
      result = yield
      break if result.size == expected_size

      sleep(0.1)
    end

    result
  end

  # Builds a rdkafka AclBindingResult double with fully decodable codes. `overrides` replaces
  # individual `matching_acl_*` codes, e.g. with 0 for a code librdkafka reports as UNKNOWN.
  def acl_binding_result(overrides = {})
    stub(
      {
        matching_acl_resource_type: Rdkafka::Bindings::RD_KAFKA_RESOURCE_TOPIC,
        matching_acl_resource_name: "it-known",
        matching_acl_pattern_type: Rdkafka::Bindings::RD_KAFKA_RESOURCE_PATTERN_LITERAL,
        matching_acl_principal: "User:known",
        matching_acl_host: "10.0.0.1",
        matching_acl_operation: Rdkafka::Bindings::RD_KAFKA_ACL_OPERATION_READ,
        matching_acl_permission_type: Rdkafka::Bindings::RD_KAFKA_ACL_PERMISSION_TYPE_ALLOW
      }.merge(overrides)
    ).responds_like_instance_of(Rdkafka::Admin::AclBindingResult)
  end

  # Mocha `yields` drops the block value, while `with_admin_wait` returns it
  def stub_with_admin(instance, admin)
    instance.define_singleton_method(:with_admin) { |&block| block.call(admin) }
  end

  let(:resource_type) { :topic }
  let(:resource_name) { generate_topic_name }
  let(:resource_pattern_type) { :literal }
  let(:principal) { "User:*" }
  let(:host) { "*" }
  let(:operation) { :all }
  let(:permission_type) { :any }
  let(:acl) { described_class.new(**defaults) }
  let(:defaults) do
    {
      resource_type: resource_type,
      resource_name: resource_name,
      resource_pattern_type: resource_pattern_type,
      principal: principal,
      host: host,
      operation: operation,
      permission_type: permission_type
    }
  end

  describe ".operation_names" do
    it "maps librdkafka operation codes to the operation names" do
      assert_equal(
        %i[read describe_configs],
        described_class.operation_names(
          [
            Rdkafka::Bindings::RD_KAFKA_ACL_OPERATION_READ,
            Rdkafka::Bindings::RD_KAFKA_ACL_OPERATION_DESCRIBE_CONFIGS
          ]
        )
      )
    end

    it "maps a code it does not know to :unknown" do
      assert_equal %i[unknown], described_class.operation_names([999])
    end
  end

  describe "#new" do
    context "when trying to create with attribute that cannot be mapped" do
      let(:resource_type) { :nothing_useful }

      it { assert_raises(Karafka::Errors::UnsupportedCaseError) { acl } }
    end

    %i[resource_type resource_pattern_type operation permission_type].each do |field|
      context "when trying to create with :unknown #{field}" do
        let(field) { :unknown }

        it { assert_raises(Karafka::Errors::UnsupportedCaseError) { acl } }
      end
    end
  end

  describe "#create" do
    let(:creation) do
      ref = described_class.create(acl)
      sleep(0.3)
      ref
    end

    context "when creating with invalid arguments" do
      it do
        error = assert_raises(Rdkafka::Config::ConfigError) { creation }

        assert_match(/Invalid/, error.message)
      end
    end

    context "when creating with valid arguments on topic" do
      let(:permission_type) { :allow }

      it { creation }

      it "expect to add the acl" do
        creation

        # ACL changes propagate asynchronously in the broker - wait for the freshly created ACL
        # to become visible instead of asserting on a global count delta, which is racy because
        # ACLs created by other (async) examples can land in the same window. The resource name
        # is unique per example, so its presence is a deterministic signal.
        present = false

        50.times do
          present = described_class.all.any? { |entry| entry.resource_name == resource_name }
          break if present

          sleep(0.1)
        end

        assert_same true, present
      end

      it { assert_equal resource_name, creation.last.resource_name }
      it { assert_equal resource_type, creation.last.resource_type }
    end

    context "when creating with valid arguments on group" do
      let(:resource_type) { :group }
      let(:permission_type) { :allow }

      it { creation }

      it "expect to add the acl" do
        creation

        # ACL changes propagate asynchronously in the broker - wait for the freshly created ACL
        # to become visible instead of asserting on a global count delta, which is racy because
        # ACLs created by other (async) examples can land in the same window. The resource name
        # is unique per example, so its presence is a deterministic signal.
        present = false

        50.times do
          present = described_class.all.any? { |entry| entry.resource_name == resource_name }
          break if present

          sleep(0.1)
        end

        assert_same true, present
      end

      it { assert_equal resource_name, creation.last.resource_name }
      it { assert_equal resource_type, creation.last.resource_type }
    end

    context "when creating with valid arguments on transactional id" do
      let(:resource_type) { :transactional_id }
      let(:permission_type) { :allow }

      it { creation }

      it "expect to add the acl" do
        creation

        # ACL changes propagate asynchronously in the broker - wait for the freshly created ACL
        # to become visible instead of asserting on a global count delta, which is racy because
        # ACLs created by other (async) examples can land in the same window. The resource name
        # is unique per example, so its presence is a deterministic signal.
        present = false

        50.times do
          present = described_class.all.any? { |entry| entry.resource_name == resource_name }
          break if present

          sleep(0.1)
        end

        assert_same true, present
      end

      it { assert_equal resource_name, creation.last.resource_name }
      it { assert_equal resource_type, creation.last.resource_type }
    end

    context "when the acl has :unknown values read from Kafka" do
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::DescribeAclHandle) }
      let(:report) { stub.responds_like_instance_of(Rdkafka::Admin::DescribeAclReport) }

      before do
        stub_with_admin(instance, admin)
        admin.stubs(:describe_acl).returns(handle)
        handle.stubs(:wait).returns(report)
        report.stubs(:acls).returns(
          [acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)]
        )
      end

      it "expect to raise without calling Kafka" do
        admin.expects(:create_acl).never

        read_acl = instance.describe(acl).first

        assert_raises(Karafka::Errors::UnsupportedCaseError) { instance.create(read_acl) }
      end
    end

    context "when the resource name, principal or host has a null byte" do
      let(:instance) { described_class.new }

      before { instance.expects(:with_admin_wait).never }

      context "when it is the resource name" do
        let(:resource_name) { "#{SecureRandom.uuid}\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.create(acl) }
        end
      end

      context "when it is the principal" do
        let(:principal) { "User:alice\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.create(acl) }
        end
      end

      context "when it is the host" do
        let(:host) { "*\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.create(acl) }
        end
      end
    end
  end

  describe "#delete" do
    let(:deletion) do
      ref = described_class.delete(acl)
      # This is needed as those operations are async
      sleep(0.3)
      ref
    end

    context "when deleting with invalid arguments" do
      it { deletion }
    end

    context "when deleting with valid acl created on a topic" do
      let(:permission_type) { :allow }

      before do
        described_class.create(acl)
        await_acl_count(1) { described_class.describe(acl) }
      end

      it { deletion }

      it do
        before_size = described_class.all.size
        deletion
        after_size = await_acl_count(before_size - 1) { described_class.all }.size

        assert_equal(-1, after_size - before_size)
      end

      it { assert_equal resource_name, deletion.last.resource_name }
      it { assert_equal resource_type, deletion.last.resource_type }
      it { assert_equal 1, deletion.size }
    end

    context "when deleting with valid acl created on a group" do
      let(:resource_type) { :group }
      let(:permission_type) { :allow }

      before do
        described_class.create(acl)
        await_acl_count(1) { described_class.describe(acl) }
      end

      it { deletion }

      it do
        before_size = described_class.all.size
        deletion
        after_size = await_acl_count(before_size - 1) { described_class.all }.size

        assert_equal(-1, after_size - before_size)
      end

      it { assert_equal resource_name, deletion.last.resource_name }
      it { assert_equal resource_type, deletion.last.resource_type }
      it { assert_equal 1, deletion.size }
    end

    context "when deleting with valid acl with multiple topic acls existing" do
      let(:permission_type) { :any }

      let(:acl1) do
        config = defaults.dup
        config[:permission_type] = :allow
        described_class.new(**config)
      end

      let(:acl2) do
        config = defaults.dup
        config[:permission_type] = :deny
        described_class.new(**config)
      end

      before do
        described_class.create(acl1)
        described_class.create(acl2)
        await_acl_count(2) { described_class.describe(acl) }
      end

      it { deletion }

      it do
        before_size = described_class.all.size
        deletion
        after_size = await_acl_count(before_size - 2) { described_class.all }.size

        assert_equal(-2, after_size - before_size)
      end

      it { assert_equal resource_name, deletion.last.resource_name }
      it { assert_equal resource_type, deletion.last.resource_type }
      it { assert_equal 2, deletion.size }
    end

    context "when deleting with valid acl created on a transactional id" do
      let(:resource_type) { :transactional_id }
      let(:permission_type) { :allow }

      before do
        described_class.create(acl)
        await_acl_count(1) { described_class.describe(acl) }
      end

      it { deletion }

      it do
        before_size = described_class.all.size
        deletion
        after_size = await_acl_count(before_size - 1) { described_class.all }.size

        assert_equal(-1, after_size - before_size)
      end

      it { assert_equal resource_name, deletion.last.resource_name }
      it { assert_equal resource_type, deletion.last.resource_type }
      it { assert_equal 1, deletion.size }
    end

    context "when deleting with valid acl with multiple transactional id acls existing" do
      let(:resource_type) { :transactional_id }
      let(:permission_type) { :any }

      let(:acl1) do
        config = defaults.dup
        config[:resource_type] = :transactional_id
        config[:permission_type] = :allow
        described_class.new(**config)
      end

      let(:acl2) do
        config = defaults.dup
        config[:resource_type] = :transactional_id
        config[:permission_type] = :deny
        described_class.new(**config)
      end

      before do
        described_class.create(acl1)
        described_class.create(acl2)
        await_acl_count(2) { described_class.describe(acl) }
      end

      it { deletion }

      it do
        before_size = described_class.all.size
        deletion
        after_size = await_acl_count(before_size - 2) { described_class.all }.size

        assert_equal(-2, after_size - before_size)
      end

      it { assert_equal resource_name, deletion.last.resource_name }
      it { assert_equal resource_type, deletion.last.resource_type }
      it { assert_equal 2, deletion.size }
    end

    context "when deleting with a host filter" do
      let(:permission_type) { :allow }

      let(:star_rule) do
        described_class.new(**defaults)
      end

      let(:host_rule) do
        config = defaults.dup
        config[:host] = "10.1.2.3"
        described_class.new(**config)
      end

      let(:any_host_filter) do
        config = defaults.dup
        config[:host] = nil
        described_class.new(**config)
      end

      before do
        described_class.create(star_rule)
        described_class.create(host_rule)

        # ACL changes propagate asynchronously in the broker - wait until both rules are visible
        # so the delete below cannot match a stale state
        await_acl_count(2) { described_class.describe(any_host_filter) }
      end

      after { described_class.delete(any_host_filter) }

      it "expect the '*' filter to delete only the rule bound to '*'" do
        deleted = described_class.delete(star_rule)

        assert_equal ["*"], deleted.map(&:host)
      end

      it "expect a nil filter to delete the rule bound to a specific host" do
        deleted = described_class.delete(any_host_filter)

        assert_equal ["*", "10.1.2.3"], deleted.map(&:host).sort
      end
    end

    context "when librdkafka returns codes it cannot decode" do
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::DeleteAclHandle) }
      let(:report) { stub.responds_like_instance_of(Rdkafka::Admin::DeleteAclReport) }

      before do
        stub_with_admin(instance, admin)
        admin.stubs(:delete_acl).returns(handle)
        handle.stubs(:wait).returns(report)
        report.stubs(:deleted_acls).returns(
          [acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)]
        )
      end

      it "expect to return the deleted entry with :unknown fields" do
        acls = instance.delete(acl)

        assert_equal 1, acls.size
        assert_equal :unknown, acls.first.resource_type
        assert_equal :unknown, acls.first.operation
        assert_equal :literal, acls.first.resource_pattern_type
        assert_equal :allow, acls.first.permission_type
        assert_equal "10.0.0.1", acls.first.host
      end
    end

    context "when the resource name, principal or host has a null byte" do
      let(:instance) { described_class.new }

      before { instance.expects(:with_admin_wait).never }

      context "when it is the resource name" do
        let(:resource_name) { "#{SecureRandom.uuid}\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.delete(acl) }
        end
      end

      context "when it is the principal" do
        let(:principal) { "User:alice\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.delete(acl) }
        end
      end

      context "when it is the host" do
        let(:host) { "*\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.delete(acl) }
        end
      end
    end
  end

  describe "#describe" do
    # Describes the current `acl` filter, polling until exactly `expected_size` entries are
    # visible. ACL propagation can lag on slow CI, so a single fixed sleep is not enough; the
    # per-test `resource_name` is unique, so the query only ever sees this test's ACLs.
    def describing(expected_size)
      await_acl_count(expected_size) { described_class.describe(acl) }
    end

    let(:permission_type) { :any }

    let(:acl1) do
      config = defaults.dup
      config[:permission_type] = :allow
      described_class.new(**config)
    end

    let(:acl2) do
      config = defaults.dup
      config[:permission_type] = :deny
      described_class.new(**config)
    end

    context "when trying to describe an acl that does not match" do
      it { assert_equal [], describing(0) }
    end

    context "when trying to describe an acl that matches one" do
      before { described_class.create(acl1) }

      it { assert_equal 1, describing(1).size }
    end

    context "when trying to describe an acl that matches many" do
      before do
        described_class.create(acl1)
        described_class.create(acl2)
      end

      it { assert_equal 2, describing(2).size }
    end

    context "when trying to describe transactional id acl that matches one" do
      let(:resource_type) { :transactional_id }
      let(:acl1) do
        config = defaults.dup
        config[:resource_type] = :transactional_id
        config[:permission_type] = :allow
        described_class.new(**config)
      end

      before { described_class.create(acl1) }

      it { assert_equal 1, describing(1).size }
      it { assert_equal :transactional_id, describing(1).first.resource_type }
      it { assert_equal resource_name, describing(1).first.resource_name }
    end

    context "when trying to describe transactional id acl that matches many" do
      let(:resource_type) { :transactional_id }
      let(:acl1) do
        config = defaults.dup
        config[:resource_type] = :transactional_id
        config[:permission_type] = :allow
        described_class.new(**config)
      end

      let(:acl2) do
        config = defaults.dup
        config[:resource_type] = :transactional_id
        config[:permission_type] = :deny
        described_class.new(**config)
      end

      before do
        described_class.create(acl1)
        described_class.create(acl2)
      end

      it { assert_equal 2, describing(2).size }
      it { assert_equal [:transactional_id], describing(2).map(&:resource_type).uniq }
      it { assert_equal [resource_name], describing(2).map(&:resource_name).uniq }
    end

    context "when librdkafka returns codes it cannot decode" do
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::DescribeAclHandle) }
      let(:report) { stub.responds_like_instance_of(Rdkafka::Admin::DescribeAclReport) }

      before do
        stub_with_admin(instance, admin)
        admin.stubs(:describe_acl).returns(handle)
        handle.stubs(:wait).returns(report)
        report.stubs(:acls).returns(
          [acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)]
        )
      end

      it "expect to return the entry with :unknown fields" do
        acls = instance.describe(acl)

        assert_equal 1, acls.size
        assert_equal :unknown, acls.first.resource_type
        assert_equal :unknown, acls.first.operation
        assert_equal :literal, acls.first.resource_pattern_type
        assert_equal :allow, acls.first.permission_type
        assert_equal "10.0.0.1", acls.first.host
      end
    end

    context "when the resource name, principal or host has a null byte" do
      let(:instance) { described_class.new }

      before { instance.expects(:with_admin_wait).never }

      context "when it is the resource name" do
        let(:resource_name) { "#{SecureRandom.uuid}\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.describe(acl) }
        end
      end

      context "when it is the principal" do
        let(:principal) { "User:alice\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.describe(acl) }
        end
      end

      context "when it is the host" do
        let(:host) { "*\0x" }

        it "expect to raise without calling Kafka" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { instance.describe(acl) }
        end
      end
    end
  end

  describe "#all" do
    let(:all) do
      # On slow CI first fetch after ACL sync may not be immediately propagated
      # We give it a bit of time to ensure we can sync up most recent full state
      sleep(0.3)
      described_class.all
    end

    let(:permission_type) { :allow }

    context "when a rule was created on the cluster" do
      before do
        described_class.create(acl)
        await_acl_count(1) { described_class.describe(acl) }
      end

      it { all }
      it { refute_empty all }
      it { assert_includes all.map(&:resource_name), acl.resource_name }
    end

    context "when listing all acls including transactional id" do
      let(:resource_type) { :transactional_id }
      let(:permission_type) { :allow }

      before do
        described_class.create(acl)
        await_acl_count(1) { described_class.describe(acl) }
      end

      it { all }
      it { refute_empty all }
      it { assert_includes all.map(&:resource_name), acl.resource_name }
      it { assert_includes all.map(&:resource_type), :transactional_id }
    end

    context "when a rule was created for a specific host" do
      let(:host) { "10.1.2.3" }

      before { described_class.create(acl) }

      after { described_class.delete(acl) }

      it "expect to return the rule with its host" do
        entries = await_acl_count(1) do
          described_class.all.select { |entry| entry.resource_name == resource_name }
        end

        assert_equal [host], entries.map(&:host)
      end
    end

    context "when librdkafka returns codes it cannot decode" do
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::DescribeAclHandle) }
      let(:report) { stub.responds_like_instance_of(Rdkafka::Admin::DescribeAclReport) }
      let(:entries) do
        [
          acl_binding_result,
          acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)
        ]
      end

      before do
        stub_with_admin(instance, admin)
        admin.stubs(:describe_acl).returns(handle)
        handle.stubs(:wait).returns(report)
        report.stubs(:acls).returns(entries)
      end

      it "expect to return all entries with unknown codes mapped to :unknown" do
        acls = instance.all

        assert_equal 2, acls.size

        known, unknown = acls

        assert_equal :topic, known.resource_type
        assert_equal :literal, known.resource_pattern_type
        assert_equal :read, known.operation
        assert_equal :allow, known.permission_type
        assert_equal "10.0.0.1", known.host

        assert_equal :unknown, unknown.resource_type
        assert_equal :literal, unknown.resource_pattern_type
        assert_equal :unknown, unknown.operation
        assert_equal :allow, unknown.permission_type
        assert_equal "it-known", unknown.resource_name
        assert_equal "User:known", unknown.principal
        assert_equal "10.0.0.1", unknown.host
      end

      it "expect to return frozen Acl instances" do
        acls = instance.all

        assert_equal 2, acls.size
        assert_same true, acls.all?(described_class)
        assert_same true, acls.all?(&:frozen?)
      end

      {
        resource_type: :matching_acl_resource_type,
        resource_pattern_type: :matching_acl_pattern_type,
        operation: :matching_acl_operation,
        permission_type: :matching_acl_permission_type
      }.each do |field, attribute|
        context "when only the #{field} code is unknown" do
          let(:entries) { [acl_binding_result(attribute => 0)] }

          it "expect to map only this field to :unknown" do
            entry = instance.all.first

            assert_equal :unknown, entry.public_send(field)
            assert_equal "it-known", entry.resource_name
            assert_equal "User:known", entry.principal
          end
        end
      end
    end
  end
end
