# docs/spinel-feedback.md BB: an `offload: true` call that ends before its
# caller first looks leaves its wake byte in the pipe, and the next call on
# that pipe holds the worker for as long as it runs. FFI, so it does not
# run under CRuby; with the fix the last line says about 50 ms, without it
# about 1,050 ms.
ENV["SPINEL_WORKERS"] = "1"

module Nap
  ffi_source <<~C
    #include <time.h>
    #include <errno.h>
    #include <stdatomic.h>
    #include <sys/ioctl.h>
    #include <sys/stat.h>
    /* when the last bb_nap began, in ms on the monotonic clock (0: none yet) */
    static _Atomic long long bb_nap_began;
    /* how many bb_nap calls have begun: tells two calls apart even when
       they begin in the same millisecond */
    static atomic_int bb_naps;
    static long long bb_now_ms(void) {
      struct timespec ts;
      clock_gettime(CLOCK_MONOTONIC, &ts);
      return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
    }
    int bb_nap(int ms) {
      atomic_store(&bb_nap_began, bb_now_ms());
      atomic_fetch_add(&bb_naps, 1);
      struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
      while (nanosleep(&ts, &ts) == -1 && errno == EINTR) {}
      return 0;
    }
    int bb_nap_began_ms(void) { return (int)(atomic_load(&bb_nap_began) % 1000000000LL); }
    int bb_naps_begun(void) { return atomic_load(&bb_naps); }
    int bb_now(void) { return (int)(bb_now_ms() % 1000000000LL); }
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
  ffi_func :bb_nap_began_ms, [], :int
  ffi_func :bb_naps_begun, [], :int
  ffi_func :bb_now, [], :int
end

calls = 0
while Nap.bb_stale_pipes == 0 && calls < 1_000_000
  Nap.bb_nap(0)
  calls += 1
end
puts "instant offloaded calls: #{calls}, pipes left holding a byte: #{Nap.bb_stale_pipes}"

# The sleeper starts its sleep only once the offloaded call has begun (its C
# side counts the call and stamps its start), so the two overlap, and the
# wake is timed from the call's start. With the worker free it wakes about
# 50 ms in; with the worker held it runs only after the call returns, about
# 1,050 ms in.
before = Nap.bb_naps_begun
woke = [0]
sleeper = Thread.new do
  while Nap.bb_naps_begun == before
    sleep 0.001
  end
  sleep 0.05
  woke[0] = Nap.bb_now - Nap.bb_nap_began_ms
end
Nap.bb_nap(1000)
sleeper.join
puts "sleep 0.05, begun once the 1 s offloaded call had, came back #{woke[0]} ms after the call began"
