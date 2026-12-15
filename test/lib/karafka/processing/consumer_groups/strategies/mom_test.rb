# frozen_string_literal: true

describe_current do
  it { assert_equal %i[manual_offset_management], described_class::FEATURES }
end
