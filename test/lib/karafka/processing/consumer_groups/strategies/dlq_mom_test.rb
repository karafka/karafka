# frozen_string_literal: true

describe_current do
  let(:combination) do
    %i[
      dead_letter_queue
      manual_offset_management
    ]
  end

  it { assert_equal combination, described_class::FEATURES }
end
