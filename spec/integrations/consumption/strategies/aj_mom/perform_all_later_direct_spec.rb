# frozen_string_literal: true

# Karafka should dispatch all jobs of a `perform_all_later` batch, also the ones scheduled for
# the past or present, because they can run right away

setup_karafka
setup_active_job

draw_routes do
  active_job_topic DT.topic
end

class Job < ActiveJob::Base
  queue_as DT.topic

  def perform(value)
    DT[:values] << value
  end
end

ActiveJob.perform_all_later(
  Job.new(1),
  Job.new(2).set(wait: 0.seconds)
)

start_karafka_and_wait_until do
  DT[:values].size >= 2
end

assert_equal [1, 2], DT[:values]
