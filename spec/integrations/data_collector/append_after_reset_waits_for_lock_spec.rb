# frozen_string_literal: true

# Arrays assigned with `DT[key] = []` lock every call like the default ones, so an append from
# one thread waits while another thread is inside the array. Without this lock, appends from many
# Virtual Partitions workers can lose entries on JRuby.

DT[:values] = []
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

appender = Thread.new { DT[:values] << 1 }

assert_equal nil, appender.join(0.5)

release << true
holder.join
appender.join

assert_equal [0, 1], DT[:values]
