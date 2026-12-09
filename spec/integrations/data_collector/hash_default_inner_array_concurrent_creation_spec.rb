# frozen_string_literal: true

# A default proc of a hash assigned to `DT[key]` runs under the hash lock, so threads that append
# to the same missing key at once share one inner array and lose no appends.

DT[:values] = Hash.new { |hash, key| hash[key] = [] }

threads = Array.new(8) do |i|
  Thread.new do
    100.times { |round| DT[:values][round] << i }
  end
end

threads.each(&:join)

assert_equal 100, DT[:values].size

DT[:values].each_value do |appends|
  assert_equal (0...8).to_a, appends.sort
end
