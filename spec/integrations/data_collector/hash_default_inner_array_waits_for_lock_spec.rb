# frozen_string_literal: true

# Arrays created by the default proc of a hash assigned to `DT[key]` lock every call, so an
# append from one thread waits while another thread is inside the array.

DT[:values] = Hash.new { |hash, key| hash[key] = [] }

DT[:values][0] << 0

inside = Queue.new
release = Queue.new

holder = Thread.new do
  DT[:values][0].each do
    inside << true
    release.pop
    break
  end
end

inside.pop

appender = Thread.new { DT[:values][0] << 1 }

assert_equal nil, appender.join(0.5)

release << true
holder.join
appender.join

assert_equal [0, 1], DT[:values][0]
