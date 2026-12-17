# frozen_string_literal: true

RSpec.describe_current do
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
    instance_double(
      Rdkafka::Admin::AclBindingResult,
      {
        matching_acl_resource_type: Rdkafka::Bindings::RD_KAFKA_RESOURCE_TOPIC,
        matching_acl_resource_name: "it-known",
        matching_acl_pattern_type: Rdkafka::Bindings::RD_KAFKA_RESOURCE_PATTERN_LITERAL,
        matching_acl_principal: "User:known",
        matching_acl_host: "10.0.0.1",
        matching_acl_operation: Rdkafka::Bindings::RD_KAFKA_ACL_OPERATION_READ,
        matching_acl_permission_type: Rdkafka::Bindings::RD_KAFKA_ACL_PERMISSION_TYPE_ALLOW
      }.merge(overrides)
    )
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
      expect(
        described_class.operation_names(
          [
            Rdkafka::Bindings::RD_KAFKA_ACL_OPERATION_READ,
            Rdkafka::Bindings::RD_KAFKA_ACL_OPERATION_DESCRIBE_CONFIGS
          ]
        )
      ).to eq(%i[read describe_configs])
    end

    it "maps a code it does not know to :unknown" do
      expect(described_class.operation_names([999])).to eq(%i[unknown])
    end
  end

  describe "#new" do
    context "when trying to create with attribute that cannot be mapped" do
      let(:resource_type) { :nothing_useful }

      it { expect { acl }.to raise_error(Karafka::Errors::UnsupportedCaseError) }
    end

    %i[resource_type resource_pattern_type operation permission_type].each do |field|
      context "when trying to create with :unknown #{field}" do
        let(field) { :unknown }

        it { expect { acl }.to raise_error(Karafka::Errors::UnsupportedCaseError) }
      end
    end
  end

  describe "#create" do
    subject(:creation) do
      ref = described_class.create(acl)
      sleep(0.3)
      ref
    end

    context "when creating with invalid arguments" do
      it { expect { creation }.to raise_error(Rdkafka::Config::ConfigError, /Invalid/) }
    end

    context "when creating with valid arguments on topic" do
      let(:permission_type) { :allow }

      it { expect { creation }.not_to raise_error }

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

        expect(present).to be(true)
      end

      it { expect(creation.last.resource_name).to eq(resource_name) }
      it { expect(creation.last.resource_type).to eq(resource_type) }
    end

    context "when creating with valid arguments on group" do
      let(:resource_type) { :group }
      let(:permission_type) { :allow }

      it { expect { creation }.not_to raise_error }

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

        expect(present).to be(true)
      end

      it { expect(creation.last.resource_name).to eq(resource_name) }
      it { expect(creation.last.resource_type).to eq(resource_type) }
    end

    context "when creating with valid arguments on transactional id" do
      let(:resource_type) { :transactional_id }
      let(:permission_type) { :allow }

      it { expect { creation }.not_to raise_error }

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

        expect(present).to be(true)
      end

      it { expect(creation.last.resource_name).to eq(resource_name) }
      it { expect(creation.last.resource_type).to eq(resource_type) }
    end

    context "when the acl has :unknown values read from Kafka" do
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::DescribeAclHandle) }
      let(:report) { instance_double(Rdkafka::Admin::DescribeAclReport) }

      before do
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:create_acl)
        allow(admin).to receive(:describe_acl).and_return(handle)
        allow(handle).to receive(:wait).and_return(report)
        allow(report).to receive(:acls).and_return(
          [acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)]
        )
      end

      it "expect to raise without calling Kafka" do
        read_acl = instance.describe(acl).first

        expect { instance.create(read_acl) }
          .to raise_error(Karafka::Errors::UnsupportedCaseError)

        expect(admin).not_to have_received(:create_acl)
      end
    end

    context "when the resource name, principal or host has a null byte" do
      let(:instance) { described_class.new }

      before { allow(instance).to receive(:with_admin_wait) }

      context "when it is the resource name" do
        let(:resource_name) { "#{SecureRandom.uuid}\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.create(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end

      context "when it is the principal" do
        let(:principal) { "User:alice\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.create(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end

      context "when it is the host" do
        let(:host) { "*\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.create(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end
    end
  end

  describe "#delete" do
    subject(:deletion) do
      ref = described_class.delete(acl)
      # This is needed as those operations are async
      sleep(0.3)
      ref
    end

    context "when deleting with invalid arguments" do
      it { expect { deletion }.not_to raise_error }
    end

    context "when deleting with valid acl created on a topic" do
      let(:permission_type) { :allow }

      before { described_class.create(acl) }

      it { expect { deletion }.not_to raise_error }
      it { expect { deletion }.to change { described_class.all.size }.by(-1) }
      it { expect(deletion.last.resource_name).to eq(resource_name) }
      it { expect(deletion.last.resource_type).to eq(resource_type) }
      it { expect(deletion.size).to eq(1) }
    end

    context "when deleting with valid acl created on a group" do
      let(:resource_type) { :group }
      let(:permission_type) { :allow }

      before { described_class.create(acl) }

      it { expect { deletion }.not_to raise_error }
      it { expect { deletion }.to change { described_class.all.size }.by(-1) }
      it { expect(deletion.last.resource_name).to eq(resource_name) }
      it { expect(deletion.last.resource_type).to eq(resource_type) }
      it { expect(deletion.size).to eq(1) }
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
      end

      it { expect { deletion }.not_to raise_error }
      it { expect { deletion }.to change { described_class.all.size }.by(-2) }
      it { expect(deletion.last.resource_name).to eq(resource_name) }
      it { expect(deletion.last.resource_type).to eq(resource_type) }
      it { expect(deletion.size).to eq(2) }
    end

    context "when deleting with valid acl created on a transactional id" do
      let(:resource_type) { :transactional_id }
      let(:permission_type) { :allow }

      before { described_class.create(acl) }

      it { expect { deletion }.not_to raise_error }
      it { expect { deletion }.to change { described_class.all.size }.by(-1) }
      it { expect(deletion.last.resource_name).to eq(resource_name) }
      it { expect(deletion.last.resource_type).to eq(resource_type) }
      it { expect(deletion.size).to eq(1) }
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
      end

      it { expect { deletion }.not_to raise_error }
      it { expect { deletion }.to change { described_class.all.size }.by(-2) }
      it { expect(deletion.last.resource_name).to eq(resource_name) }
      it { expect(deletion.last.resource_type).to eq(resource_type) }
      it { expect(deletion.size).to eq(2) }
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

        expect(deleted.map(&:host)).to eq(["*"])
      end

      it "expect a nil filter to delete the rule bound to a specific host" do
        deleted = described_class.delete(any_host_filter)

        expect(deleted.map(&:host)).to contain_exactly("*", "10.1.2.3")
      end
    end

    context "when librdkafka returns codes it cannot decode" do
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::DeleteAclHandle) }
      let(:report) { instance_double(Rdkafka::Admin::DeleteAclReport) }

      before do
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:delete_acl).and_return(handle)
        allow(handle).to receive(:wait).and_return(report)
        allow(report).to receive(:deleted_acls).and_return(
          [acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)]
        )
      end

      it "expect to return the deleted entry with :unknown fields" do
        acls = instance.delete(acl)

        expect(acls.size).to eq(1)
        expect(acls.first.resource_type).to eq(:unknown)
        expect(acls.first.operation).to eq(:unknown)
        expect(acls.first.resource_pattern_type).to eq(:literal)
        expect(acls.first.permission_type).to eq(:allow)
        expect(acls.first.host).to eq("10.0.0.1")
      end
    end

    context "when the resource name, principal or host has a null byte" do
      let(:instance) { described_class.new }

      before { allow(instance).to receive(:with_admin_wait) }

      context "when it is the resource name" do
        let(:resource_name) { "#{SecureRandom.uuid}\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.delete(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end

      context "when it is the principal" do
        let(:principal) { "User:alice\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.delete(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end

      context "when it is the host" do
        let(:host) { "*\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.delete(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end
    end
  end

  describe "#describe" do
    # Describes the current `acl` filter, polling until exactly `expected_size` entries are
    # visible. ACL propagation can lag on slow CI, so a single fixed sleep is not enough; the
    # per-example `resource_name` is unique, so the query only ever sees this example's ACLs.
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
      it { expect(describing(0)).to eq([]) }
    end

    context "when trying to describe an acl that matches one" do
      before { described_class.create(acl1) }

      it { expect(describing(1).size).to eq(1) }
    end

    context "when trying to describe an acl that matches many" do
      before do
        described_class.create(acl1)
        described_class.create(acl2)
      end

      it { expect(describing(2).size).to eq(2) }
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

      it { expect(describing(1).size).to eq(1) }
      it { expect(describing(1).first.resource_type).to eq(:transactional_id) }
      it { expect(describing(1).first.resource_name).to eq(resource_name) }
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

      it { expect(describing(2).size).to eq(2) }
      it { expect(describing(2).map(&:resource_type).uniq).to eq([:transactional_id]) }
      it { expect(describing(2).map(&:resource_name).uniq).to eq([resource_name]) }
    end

    context "when librdkafka returns codes it cannot decode" do
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::DescribeAclHandle) }
      let(:report) { instance_double(Rdkafka::Admin::DescribeAclReport) }

      before do
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:describe_acl).and_return(handle)
        allow(handle).to receive(:wait).and_return(report)
        allow(report).to receive(:acls).and_return(
          [acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)]
        )
      end

      it "expect to return the entry with :unknown fields" do
        acls = instance.describe(acl)

        expect(acls.size).to eq(1)
        expect(acls.first.resource_type).to eq(:unknown)
        expect(acls.first.operation).to eq(:unknown)
        expect(acls.first.resource_pattern_type).to eq(:literal)
        expect(acls.first.permission_type).to eq(:allow)
        expect(acls.first.host).to eq("10.0.0.1")
      end
    end

    context "when the resource name, principal or host has a null byte" do
      let(:instance) { described_class.new }

      before { allow(instance).to receive(:with_admin_wait) }

      context "when it is the resource name" do
        let(:resource_name) { "#{SecureRandom.uuid}\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.describe(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end

      context "when it is the principal" do
        let(:principal) { "User:alice\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.describe(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end

      context "when it is the host" do
        let(:host) { "*\0x" }

        it "expect to raise without calling Kafka" do
          expect { instance.describe(acl) }
            .to raise_error(Karafka::Errors::InvalidConfigurationError)

          expect(instance).not_to have_received(:with_admin_wait)
        end
      end
    end
  end

  describe "#all" do
    subject(:all) do
      # On slow CI first fetch after ACL sync may not be immediately propagated
      # We give it a bit of time to ensure we can sync up most recent full state
      sleep(0.3)
      described_class.all
    end

    let(:permission_type) { :allow }

    context "when a rule was created on the cluster" do
      before { described_class.create(acl) }

      it { expect { all }.not_to raise_error }
      it { expect(all).not_to be_empty }
      it { expect(all.map(&:resource_name)).to include(acl.resource_name) }
    end

    context "when listing all acls including transactional id" do
      let(:resource_type) { :transactional_id }
      let(:permission_type) { :allow }

      before { described_class.create(acl) }

      it { expect { all }.not_to raise_error }
      it { expect(all).not_to be_empty }
      it { expect(all.map(&:resource_name)).to include(acl.resource_name) }
      it { expect(all.map(&:resource_type)).to include(:transactional_id) }
    end

    context "when a rule was created for a specific host" do
      let(:host) { "10.1.2.3" }

      before { described_class.create(acl) }

      after { described_class.delete(acl) }

      it "expect to return the rule with its host" do
        entries = await_acl_count(1) do
          described_class.all.select { |entry| entry.resource_name == resource_name }
        end

        expect(entries.map(&:host)).to eq([host])
      end
    end

    context "when librdkafka returns codes it cannot decode" do
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::DescribeAclHandle) }
      let(:report) { instance_double(Rdkafka::Admin::DescribeAclReport) }
      let(:entries) do
        [
          acl_binding_result,
          acl_binding_result(matching_acl_resource_type: 0, matching_acl_operation: 0)
        ]
      end

      before do
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:describe_acl).and_return(handle)
        allow(handle).to receive(:wait).and_return(report)
        allow(report).to receive(:acls).and_return(entries)
      end

      it "expect to return all entries with unknown codes mapped to :unknown" do
        acls = instance.all

        expect(acls.size).to eq(2)

        known, unknown = acls

        expect(known.resource_type).to eq(:topic)
        expect(known.resource_pattern_type).to eq(:literal)
        expect(known.operation).to eq(:read)
        expect(known.permission_type).to eq(:allow)
        expect(known.host).to eq("10.0.0.1")

        expect(unknown.resource_type).to eq(:unknown)
        expect(unknown.resource_pattern_type).to eq(:literal)
        expect(unknown.operation).to eq(:unknown)
        expect(unknown.permission_type).to eq(:allow)
        expect(unknown.resource_name).to eq("it-known")
        expect(unknown.principal).to eq("User:known")
        expect(unknown.host).to eq("10.0.0.1")
      end

      it "expect to return frozen Acl instances" do
        acls = instance.all

        expect(acls.size).to eq(2)
        expect(acls.all?(described_class)).to be(true)
        expect(acls.all?(&:frozen?)).to be(true)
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

            expect(entry.public_send(field)).to eq(:unknown)
            expect(entry.resource_name).to eq("it-known")
            expect(entry.principal).to eq("User:known")
          end
        end
      end
    end
  end
end
