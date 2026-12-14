# frozen_string_literal: true

describe Karafka::Declaratives::Repository do
  let(:repository) { described_class.new }

  describe "#find_or_create" do
    it "creates a new topic declaration" do
      topic = repository.find_or_create(:orders)
      assert_kind_of Karafka::Declaratives::Topic, topic
      assert_equal "orders", topic.name
    end

    it "returns the same declaration for the same name" do
      first = repository.find_or_create(:orders)
      second = repository.find_or_create(:orders)
      assert_same second, first
    end

    it "handles string and symbol names as equivalent" do
      sym = repository.find_or_create(:orders)
      str = repository.find_or_create("orders")
      assert_same str, sym
    end
  end

  describe "#active" do
    before do
      repository.find_or_create(:active_topic)
      inactive = repository.find_or_create(:inactive_topic)
      inactive.active(false)
    end

    it "returns only active topics" do
      topics = repository.active
      assert_equal 1, topics.size
      assert_equal "active_topic", topics.first.name
    end
  end

  describe "#find" do
    it "returns nil for unknown topics" do
      assert_nil repository.find(:unknown)
    end

    it "returns the topic if it exists" do
      repository.find_or_create(:orders)
      assert_kind_of Karafka::Declaratives::Topic, repository.find(:orders)
    end
  end

  describe "#each" do
    before do
      repository.find_or_create(:topic_a)
      repository.find_or_create(:topic_b)
    end

    it "yields each topic" do
      names = []
      repository.each { |topic| names << topic.name }
      assert_equal ["topic_a", "topic_b"].sort, names.sort
    end
  end

  describe "#size" do
    it "returns 0 for empty repository" do
      assert_equal 0, repository.size
    end

    it "returns the number of declarations" do
      repository.find_or_create(:a)
      repository.find_or_create(:b)
      assert_equal 2, repository.size
    end
  end

  describe "#empty?" do
    it "returns true when empty" do
      assert_same true, repository.empty?
    end

    it "returns false when not empty" do
      repository.find_or_create(:a)
      assert_same false, repository.empty?
    end
  end

  describe "#clear" do
    it "removes all declarations" do
      repository.find_or_create(:a)
      repository.clear
      assert_same true, repository.empty?
    end

    context "when groups are declared" do
      before { repository.find_or_create_group(:orders_app, :consumer) }

      it "removes them too" do
        repository.clear
        assert_empty repository.groups
      end
    end
  end

  describe "#find_or_create_group" do
    it "creates a new group declaration" do
      group = repository.find_or_create_group(:orders_app, :share)
      assert_kind_of Karafka::Declaratives::Group, group
      assert_equal "orders_app", group.name
      assert_equal :share, group.type
    end

    it "returns the same declaration for the same string or symbol group id" do
      first = repository.find_or_create_group(:orders_app, :consumer)
      second = repository.find_or_create_group("orders_app", :share)
      assert_same first, second
      assert_equal :consumer, second.type
    end

    it "does not add a topic declaration" do
      repository.find_or_create_group(:orders_app, :consumer)
      assert_same true, repository.empty?
    end
  end

  describe "#find_group" do
    it "returns nil for unknown groups" do
      assert_nil repository.find_group(:unknown)
    end

    it "returns the group declaration" do
      group = repository.find_or_create_group(:orders_app, :consumer)
      assert_same group, repository.find_group("orders_app")
    end
  end

  describe "#groups" do
    it "returns all group declarations" do
      repository.find_or_create_group(:a, :consumer)
      repository.find_or_create_group(:b, :share)
      assert_equal %w[a b], repository.groups.map(&:name)
    end
  end
end
