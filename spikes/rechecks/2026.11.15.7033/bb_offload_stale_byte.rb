# docs/spinel-feedback.md BB: an `offload: true` call that ends before its
# caller first looks leaves its wake byte in the pipe, and the next call on
# that pipe holds the worker for as long as it runs. FFI, so it does not
# run under CRuby; with the fix the last line says about 50 ms.
ENV["SPINEL_WORKERS"] = "1"

module Nap
  ffi_source <<~C
    #include <time.h>
    #include <errno.h>
    #include <sys/ioctl.h>
    #include <sys/stat.h>
    int bb_nap(int ms) {
      struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
      while (nanosleep(&ts, &ts) == -1 && errno == EINTR) {}
      return 0;
    }
    /* how many pipes of this process hold unread bytes */
    int bb_stale_pipes(void) {
      int n = 0;
      for (int fd = 3; fd < 1024; fd++) {
        struct stat st;
        if (fstat(fd, &st) != 0 || !S_ISFIFO(st.st_mode)) continue;
        int avail = 0;
        if (ioctl(fd, FIONREAD, &avail) == 0 && avail > 0) n++;
      }
      return n;
    }
  C
  ffi_func :bb_nap, [:int], :int, offload: true
  ffi_func :bb_stale_pipes, [], :int
end

def mono = Process.clock_gettime(Process::CLOCK_MONOTONIC)

calls = 0
while Nap.bb_stale_pipes == 0 && calls < 1_000_000
  Nap.bb_nap(0)
  calls += 1
end
puts "instant offloaded calls: #{calls}, pipes left holding a byte: #{Nap.bb_stale_pipes}"

woke = [0.0]
t0 = mono
sleeper = Thread.new do
  sleep 0.05
  woke[0] = mono - t0
end
sleep 0.01
Nap.bb_nap(1000)
sleeper.join
puts "sleep 0.05 beside a 1 s offloaded call came back after #{(woke[0] * 1000).round} ms"
