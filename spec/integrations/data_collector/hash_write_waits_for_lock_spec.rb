# frozen_string_literal: true

# Hashes assigned with `DT[key] = {}` lock every call, so a write from one thread waits while
# another thread is inside the hash.

DT[:values] = {}
DT[:values][0] = 0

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

writer = Thread.new { DT[:values][1] = 1 }

assert_equal nil, writer.join(0.5)

release << true
holder.join
writer.join

assert_equal({ 0 => 0, 1 => 1 }, DT[:values])
