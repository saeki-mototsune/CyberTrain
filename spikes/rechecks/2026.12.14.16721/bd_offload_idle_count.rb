# Spinel feedback BD (docs/spinel-feedback.md): an offloaded call queued
# behind long offloaded calls while a woken pool thread still counts as idle.
# WAITERS green threads start gate_wait (an offloaded C loop that returns 1 once
# the gate opens, 0 after 1 s); the main thread then opens the gate with
# another offloaded call. Expected: every iteration opens at once (bad=0).
# On 2026.12.14.16721 some iterations take 1 s or more and their waiters time
# out, most often the first (a pool of one or two threads).
ENV["SPINEL_WORKERS"] = "2"
module Gate
  ffi_source <<~C
    #include <time.h>
    #include <unistd.h>
    static volatile int gate_open = 0;
    long gate_wait(long ms) {
      for (long i = 0; i < ms * 10; i++) {
        if (__atomic_load_n(&gate_open, __ATOMIC_ACQUIRE)) return 1;
        usleep(100);
      }
      return 0;
    }
    long gate_set(long v) { __atomic_store_n(&gate_open, (int)v, __ATOMIC_RELEASE); return v; }
  C
  ffi_func :gate_wait, [:long], :long, offload: true
  ffi_func :gate_set, [:long], :long, offload: true
end

def mono = Process.clock_gettime(Process::CLOCK_MONOTONIC)

bad = 0
iters = (ENV["ITERS"] || "30").to_i
waiters = (ENV["WAITERS"] || "4").to_i
iters.times do |it|
  Gate.gate_set(0)
  ths = []
  waiters.times { ths << Thread.new { Gate.gate_wait(1000) } }
  sleep 0.01
  t0 = mono
  Gate.gate_set(1)
  took = mono - t0
  res = ths.map(&:value)
  timed_out = res.count { |v| v == 0 }
  if took > 0.5 || timed_out > 0
    bad += 1
    puts "iter #{it}: opener took #{took.round(3)} s, #{timed_out} waiters timed out"
  end
end
puts "bad=#{bad}/#{iters}"
