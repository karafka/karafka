# frozen_string_literal: true

describe_current do
  let(:seek) { described_class.new(topic_name, partition, offset) }

  let(:topic_name) { rand.to_s }
  let(:partition) { rand(100) }
  let(:offset) { rand(100) }

  it { assert_equal topic_name, seek.topic }
  it { assert_equal partition, seek.partition }
  it { assert_equal offset, seek.offset }
end
