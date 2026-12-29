# frozen_string_literal: true

describe_current do
  let(:contract) { described_class.new }

  let(:result) { contract.call({ resources: resources }) }

  context "when all the resources are unique" do
    let(:resources) { [[:topic, "billing"], [:topic, "orders"], [:broker, "1"]] }

    it { assert_predicate result, :success? }
  end

  context "when there are no resources" do
    let(:resources) { [] }

    it { assert_predicate result, :success? }
  end

  context "when there is a single resource" do
    let(:resources) { [[:topic, "billing"]] }

    it { assert_predicate result, :success? }
  end

  context "when the same name is used under two types" do
    let(:resources) { [[:topic, "1"], [:broker, "1"], [:group, "1"]] }

    it { assert_predicate result, :success? }
  end

  context "when a topic resource is given twice in a row" do
    let(:resources) { [[:topic, "billing"], [:topic, "billing"]] }

    it { refute_predicate result, :success? }
    it { assert_equal({ resources: 'topic "billing" given more than once' }, result.errors) }
  end

  context "when a broker resource is given twice" do
    let(:resources) { [[:broker, "1"], [:broker, "1"]] }

    it { refute_predicate result, :success? }
    it { assert_equal({ resources: 'broker "1" given more than once' }, result.errors) }
  end

  context "when a group resource is given twice" do
    let(:resources) { [[:group, "orders"], [:group, "orders"]] }

    it { refute_predicate result, :success? }
    it { assert_equal({ resources: 'group "orders" given more than once' }, result.errors) }
  end

  context "when the duplicate is not adjacent" do
    let(:resources) { [[:topic, "billing"], [:topic, "orders"], [:topic, "billing"]] }

    it "expect to name the first repeated resource" do
      assert_equal({ resources: 'topic "billing" given more than once' }, result.errors)
    end
  end

  context "when a resource is given three times" do
    let(:resources) { [[:topic, "billing"], [:topic, "billing"], [:topic, "billing"]] }

    it { refute_predicate result, :success? }
    it { assert_equal({ resources: 'topic "billing" given more than once' }, result.errors) }
  end

  context "when two different resources are each given twice" do
    let(:resources) do
      [[:topic, "billing"], [:topic, "orders"], [:topic, "billing"], [:topic, "orders"]]
    end

    it "expect to name the first repeated resource" do
      assert_equal({ resources: 'topic "billing" given more than once' }, result.errors)
    end
  end

  context "when two names reach librdkafka as the same bytes in different encodings" do
    let(:resources) { [[:topic, "zażółć"], [:topic, "zażółć".b]] }

    it { refute_predicate result, :success? }
  end

  context "when the resources are not an array" do
    let(:resources) { "billing" }

    it { refute_predicate result, :success? }
  end

  context "when the key is missing" do
    let(:result) { contract.call({}) }

    it { refute_predicate result, :success? }
  end
end
