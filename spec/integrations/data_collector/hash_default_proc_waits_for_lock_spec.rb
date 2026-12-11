# frozen_string_literal: true

# A default proc of a hash assigned to `DT[key]` runs under the hash lock, so a thread reading
# the same missing key waits for it and both threads share one inner array.

inside = Queue.new
release = Queue.new

DT[:values] = Hash.new do |hash, key|
  inside << true
  release.pop
  hash[key] = []
end

creator = Thread.new { DT[:values][0] << 0 }

inside.pop

reader = Thread.new { DT[:values][0] << 1 }

assert_equal nil, reader.join(0.5)

2.times { release << true }
creator.join
reader.join

assert_equal [0, 1], DT[:values][0].sort
assert_equal 1, DT[:values].size
