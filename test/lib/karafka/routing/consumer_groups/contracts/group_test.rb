# frozen_string_literal: true

describe_current do
  let(:check) { described_class.new.call(config) }

  let(:topics) do
    [
      {
        id: "id",
        name: "name",
        consumer: Class.new,
        deserializer: Class.new,
        kafka: { "bootstrap.servers" => "localhost:9092" },
        max_wait_time: 10_000,
        max_messages: 10,
        manual_offset_management: true,
        initial_offset: "earliest",
        subscription_group: nil
      }
    ]
  end

  let(:config) do
    {
      id: "id",
      deserializer: Class.new,
      topics: topics
    }
  end

  context "when we check for the errors yml file reference" do
    it "expect to have all of them defined" do
      stringified = described_class.config.error_messages.to_s

      described_class.rules.each do |rule|
        assert_includes stringified, rule.path.last.to_s
      end
    end
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when we validate topics" do
    context "when topics is an empty array" do
      before { config[:topics] = [] }

      it { refute_predicate check, :success? }
    end

    context "when topics is not an array" do
      before { config[:topics] = nil }

      it { refute_predicate check, :success? }
    end

    context "when topics names are not unique" do
      before { config[:topics][1] = config[:topics][0].dup }

      it { refute_predicate check, :success? }
      it { check.errors }
    end

    context "when topics names are unique" do
      before do
        config[:topics][1] = config[:topics][0].dup
        config[:topics][1][:name] = rand.to_s
      end

      it { assert_predicate check, :success? }
    end

    context "when considering namespacing" do
      before { config[:topics][0][:name] = "some.namespaced.topic-name" }

      context "when topics names are unique" do
        before do
          config[:topics][1] = config[:topics][0].dup
          config[:topics][1][:name] = "another_namespaced_topic-name"
        end

        it { assert_predicate check, :success? }
      end

      context "when topics names are not unique" do
        before do
          config[:topics][1] = config[:topics][0].dup
          config[:topics][1][:name] = "some_namespaced_topic-name"
        end

        it { refute_predicate check, :success? }
      end

      context "when a namespaced topic without a collision follows the colliding ones" do
        before do
          config[:topics] = %w[a_b a.b x_y].map { |name| topics[0].merge(name: name) }
        end

        it { refute_predicate check, :success? }

        it "expect to report the namespacing error" do
          assert_includes check.errors[:topics], "unique considering namespacing styles"
        end
      end

      context "when several namespaced topics without collisions follow the colliding ones" do
        before do
          names = %w[a.b a_b x_y c.d e_f g.h.i]
          config[:topics] = names.map { |name| topics[0].merge(name: name) }
        end

        it { refute_predicate check, :success? }
      end

      context "when many namespaced topics have distinct names" do
        before do
          names = %w[a_b a.c x_y c.d e_f g.h.i plain]
          config[:topics] = names.map { |name| topics[0].merge(name: name) }
        end

        it { assert_predicate check, :success? }
      end

      context "when strict_topics_namespacing is set to false" do
        before do
          config[:topics][1] = config[:topics][0].dup
          config[:topics][1][:name] = "some_namespaced_topic-name"
          Karafka::App.config.strict_topics_namespacing = false
        end

        after { Karafka::App.config.strict_topics_namespacing = true }

        it { assert_predicate check, :success? }
      end
    end
  end

  context "when we validate id" do
    context "when id is nil" do
      before { config[:id] = nil }

      it { refute_predicate check, :success? }
    end

    context "when id is not a string" do
      before { config[:id] = 2 }

      it { refute_predicate check, :success? }
    end

    context "when id is an invalid string" do
      before { config[:id] = "%^&*(" }

      it { refute_predicate check, :success? }
    end

    context "when id is longer than 249 characters" do
      before { config[:id] = "a" * 250 }

      it { assert_predicate check, :success? }
    end
  end

  describe "#topic_unique_key" do
    let(:topic) { topics.first }

    it "expect it to be based by name" do
      assert_equal "name", described_class.topic_unique_key(topic)
    end
  end
end
