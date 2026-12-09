# frozen_string_literal: true

# A hash with a default value assigned to `DT[key]` keeps that default, so counters work on it.

DT[:counts] = Hash.new(0)
DT[:counts][:a] += 1
DT[:counts][:a] += 1

assert_equal 2, DT[:counts][:a]
assert_equal 0, DT[:counts][:missing]
