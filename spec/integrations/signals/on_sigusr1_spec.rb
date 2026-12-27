# frozen_string_literal: true

# When a Karafka::Process instance supervises an on_sigusr1 callback, delivering a real SIGUSR1
# signal to the process should run that callback.

setup_karafka

queue = Queue.new
process = Karafka::Process.new
process.on_sigusr1 { queue << :ran }
process.supervise

assert process.supervised?

Process.kill("USR1", Process.pid)

assert_equal :ran, queue.pop(timeout: 5)
