# frozen_string_literal: true

# Sets assigned with `DT[key] = Set.new` lock every call, so an add from one thread waits while
# another thread is inside the set.

DT[:values] = Set.new
DT[:values] << 0

inside = Queue.new
release = Queue.new

holder = Thread.new do
  DT[:values].each do
    inside << true
    release.pop
    break
  end
end

inside.pop

adder = Thread.new { DT[:values] << 1 }

assert_equal nil, adder.join(0.5)

release << true
holder.join
adder.join

assert_equal Set[0, 1], DT[:values]
