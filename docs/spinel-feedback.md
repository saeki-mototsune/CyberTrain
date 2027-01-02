# Feedback for Spinel

This document is the one record of what Spinel does that CyberTrain has had
to know about, and of where each behaviour stands: what happens, the
program that shows it, what is asked of Spinel, where it stands upstream
and in the pin, and whether it is closed. Each behaviour is an item whose
identifier never changes: a digit (1 to 7), a letter (A to BY so far; the
next is BZ) or, for a behaviour first written as a rule of spikes/NOTES.md
and never lettered, "rule N". "Item register" lists them all.

[spikes/](../spikes/README.md) is the other half and does not say where a
behaviour stands on the pin.
It holds the programs, and [spikes/NOTES.md](../spikes/NOTES.md), the
numbered rules that say how CyberTrain's code is written because of an
item. Each rule and each program names its item here and is kept until
that item is closed. For how the framework is written, the rule and the
code are the authority, and the "What CyberTrain does" columns here are a
summary for a reader upstream, as of their section's date. For what Spinel
does on a build, this document is the authority, and NOTES points here.

The pin is @@TAG@@ (@@SHA@@), the tag of the
[saeki-mototsune/spinel](https://github.com/saeki-mototsune/spinel) fork
that `Cybertrain::SPINEL_TAG` names (cybertrain/version.rb). It carries
matz/spinel master up to @@UP@@. The items and rules of
"Run on 2027-01-02" were run on a master it contains, those of "Run on
2026-12-26" on 2026.12.26.20500 (7750ca93d3), the pin before it, and their
rows name the build or say "passes (run)" on the strength of that run. Everything else was last read and run
against 2026.12.21.20494 (cb807c61bc), the pin of 2026-12-22, which
carries matz/spinel master up to 7f6c766c50 (2026-12-21 14:41 +0900): there
"the pin" means that tag. Other builds are named where they are used:
a fork tag carries its date in its name (2026.10.09-7009 and
2026.10.25-7018 are two earlier packages of the fork), 2026.09.12 is
matz/spinel's release, which CyberTrain was pinned to until 2026-10-26,
and a matz/spinel master commit is named by its hash. 2026.12.21.20492
(f649a55076) is the fork's tag before 2026.12.21.20494; it carries matz/spinel
master up to #17151 (df0413f433). 2026.12.21.20494 adds 32 matz/spinel commits to
it (`git log 2026.12.21.20492..2026.12.21.20494`), and the fork's own
files are the same in both tags.

Every status here rests on a reading, on a run, or on both, and says which:

- **Read**: on 2026-12-22, matz/spinel master at a67486ba6e (2026-12-22
  12:35 +0900) and the tree of 2026.12.21.20492 were read: for each item,
  the commit that fixes it and that commit's test where there is one,
  Spinel's documents (docs/limitations.md, docs/thread.md, docs/FFI.md,
  docs/spin.md and others) and, where an item needed it, the runtime,
  compiler and spin sources. A commit is in the pin when `git merge-base
  --is-ancestor` says it is in 2026.12.21.20492, which the pin contains.
  The 32 commits the pin adds are all in a67486ba6e, so the reading
  covers them; they change the analyzer and the code generator under
  src/, fluxpinel/src/walk.c, lib/sp_poly_cold.c, lib/spinel_rt.h, one
  row of docs/limitations.md (`instance_method` on a runtime Class
  value), and tests. Nothing was compiled for the reading.
- **Run**: on 2026-12-22, on Linux x86_64 (gcc 13.3.0, `-O 0`) beside
  CRuby 3.3.6, the saved programs under spikes/ that need nothing else on
  the load path, small programs of the shapes the documents describe, and
  three programs that load the framework (at 2a57d20 or later) were
  compiled with 2026.12.21.20492 and, except those that load the
  framework, with matz/spinel master e4afaf5d4 (2026-12-22), and their
  output was compared with CRuby's. The two builds gave the same result
  for every program. e4afaf5d4 holds every commit the pin adds to
  2026.12.21.20492, so the pin's compiler lies between the two builds; a
  build of the pin's own tag was not run, nothing was run on macOS, and no
  earlier pin was built as a control, so a pass says how these builds
  behave and not which commit changed it. "Status by rule", "Run on
  2026-12-22", lists what was run. Two builds of matz/spinel master with
  the fixes of saeki-mototsune/spinel#27 were run on 2026-12-23 ("Run on
  2026-12-23").

A status says "read" when it rests on the reading and "run" when it rests
on the run; where the two differ, the run decides. A run on an earlier
build names that build.

The programs are under [spikes/](../spikes/README.md); the rules the
framework follows are in [spikes/NOTES.md](../spikes/NOTES.md); the
measurements are in [benchmark.md](benchmark.md) and
[performance-next.md](performance-next.md).

## Item register

One row per item, with where it stands against the pinned build. An item is
a digit, a letter or "rule N", as the top of this document says; the "Rules"
column gives the rules of spikes/NOTES.md that exist because of it. Which
program shows an item is in the READMEs under
[spikes/](../spikes/README.md), not here.

An item is **closed** by one pull request of its own that does these three
things together, and the row then names the date, the pull request and
the test:

1. it removes the workaround from the framework and names a compiled test
   (`test/`) of the framework's own shape written the plain way, or the
   row says the item never had a workaround;
2. it sets the last line of each of the item's rules in spikes/NOTES.md to
   "Closed (docs/spinel-feedback.md X): kept for its number.";
3. it sets the item's row here to `closed`.

It can do so once the item's program prints CRuby's result on the pinned
build, or once the item is withdrawn as not a Spinel behaviour. Until then
a fix upstream is not closed: a fixing commit in the pin is not a licence
to drop an active workaround (spikes/NOTES.md, "Maintaining this
inventory"). Items of kind "constraint" and "refusal by design" (how Spinel
is; nothing is asked) and the records that are not Spinel items are never
closed, and their rules are permanent.

Once an item is closed, that pull request or a later one may delete the
item's programs under spikes/ and cut the body of its rule in
spikes/NOTES.md down to the "Closed" line, after rewriting every comment
under cybertrain/, test/, script/, docs/ and examples/ that gives "rule N"
as a present reason. The rule number and the item's identifier are never
reused, and the item's row here stays as the record.

A row closed by the pin's moving to a build with the fix names that build
in "Closed by", and the test where there is one.

Kinds: **bug** (differs from CRuby or stops a build, and is not by
design), **cost** (time or memory, not a wrong result), **refusal by
design**, **constraint** (how Spinel or its tools are) and **record** (not
a Spinel item: ordinary Ruby, a form that works, a measurement or advice
on writing tests, kept in spikes/NOTES.md as a rule the code cites).

A state rests on the run where the item's program was run on
2026-12-22 (the top of this document), and on the reading otherwise: the
matz/spinel commit and its test were found in the checkout and checked to
be ancestors of the pin, or the pin's code or documents were read. A row
whose state rests on the run says what the reading found after
"Upstream:". A row that names an earlier build for a run says so.

States:

- `passes (run), workaround still in place`: the item's program, run,
  prints CRuby's result, and the framework is still written around the
  item.
- `passes (run), no workaround`: the same, and nothing in the framework
  is written around the item. These are the candidates for a closing pull
  request.
- `open`: the pin still has the behaviour: the item's program, run, still
  shows it, or, where no program was run, the pin's code, read, does.
- `fixed upstream, workaround still in place`: a matz/spinel commit whose
  test has the item's shape is in the pin, the item's program was not
  run, and the framework is still written around the item.
- `fixed upstream, no workaround`: the same, and nothing in the framework
  is written around the item.
- `upstream unknown`: no matz/spinel commit whose test has the item's
  shape was found, and no run shows the item gone. The last recorded run,
  where there is one, follows. "Not reduced" adds that the item was seen in the framework
  only.
- `documented upstream`: Spinel documents the behaviour or keeps it by
  design; the row names the document or the commit.
- `closed`, as defined above.
- `settled`: a constraint, a refusal by design or a record; nothing is
  asked, and a run the row gives does not change the state.

| Item | Kind | Rules | State against 2026.12.21.20494 | Closed by |
| --- | --- | --- | --- | --- |
| 1 | constraint | 58, 65 | upstream unknown: no Spinel commit names the generated-new shape; rule 65's argument-list shape is held by matz/spinel#8842 (test/path_call_args_rooted.rb), in the pin. `SafeString.of` (cybertrain/html.rb) and the locals of rules 58 and 65 stay, both rules Permanent |  |
| 2 | bug | 56 | closed; the callers' `x.to_s` stays as rule 56's guidance for speed. No Spinel commit was found that fixes the narrowing | 2026.10.27.7020: `Html.escape` (cybertrain/html.rb) has no `case value when String` and takes `str = value.to_s` |
| 3 | bug |  | closed | 2026.10.26.7019 (#10257, test/array_conditional_alias_widening.rb); never had a workaround. A case of more than sixteen arms is #10417, in 2026.10.27.7020 and the pin |
| 4 | cost |  | closed | 2026.10.27.7020 (#8702, #10024); never had a workaround |
| 5 (a) | cost |  | fixed upstream, workaround still in place: matz/spinel#12747 (test/gc_full_cadence_request_garbage.rb), in the pin; aging stays off while the slab is on (lib/sp_gc.c). The Dockerfile `cybertrain new` writes (cybertrain/cli/templates.rb) and examples/blog/Dockerfile set `SPINEL_GC_FULL_INTERVAL=8`; whether that is still needed was not measured on the pin |  |
| 5 (b) | cost |  | fixed upstream, no workaround: matz/spinel#11646 (test/gc_one_cpu_sweeps_inline.rb, made stricter by #11697), in the pin; CyberTrain never set `SPINEL_GC_CONC=0` |  |
| 6 | cost |  | documented upstream: Spinel's docs/spin.md keeps the platform allocator the default and offers jemalloc through the manifest's `allocator` field (fd2e348c33); Spinel's own slab allocator for objects and Strings is on by default (d43371a801). The spin.toml `cybertrain new` writes has `allocator = "jemalloc"` as a commented-out line. Not measured on the pin |  |
| 7 | cost | 57 | upstream unknown, not reduced: no Spinel Mutex or scheduler commit with a test of this shape was found. A probe of 32 threads and one Mutex on a shared Hash shows no wait over 20 ms at `SPINEL_WORKERS` 1, 2 and 4 (2026-12-23); the benchmark that stalled was not run again. Locks stay off the request path (`Helpers.route_key`, cybertrain/template/helpers.rb) |  |
| A | bug |  | closed | 2026.10.26.7019 (#10254, test/instance_eval_bare_call_block_params.rb); never had a workaround |
| B | constraint | 59 | settled: documented upstream. An `ffi_func`'s extern is under a private asm-labelled name, and an `ffi_source` call to a function nothing declares is a build error (matz/spinel#10255, test/reject/ffi_source_undeclared_call.rb; docs/FFI.md). cybertrain/db/sqlite_ffi.rb declares what it calls |  |
| C | bug |  | closed | 2026.10.26.7019 (#10258, #10259) and, for the refusal under it, 2026.11.04.7026 (#10525, #10524): test/template_engine.rb passes the Hash through a local, and test/client.rb and test/router.rb write the attribute writes the plain way |
| D | constraint | 25 | settled: by design. Run: rechecks/2026.11.15.7033/r25_to_i.rb raises RangeError past 2**63-1. 412a2200c8 makes `String#to_i` raise RangeError there, and Spinel's docs/int-overflow.md and docs/limitations.md document it. CyberTrain checks the number of digits before `to_i` (`HttpClient.content_length`, cybertrain/http_client.rb) |  |
| E | cost |  | upstream unknown: a measurement with no reduced program; not measured on the pin. Nothing in CyberTrain is written around it |  |
| F | bug | 126 | closed | 2026.10.26.7019 (#10260, test/nil_call_argument_keeps_side_effects.rb). Nothing in CyberTrain cites rule 126; its workaround is spinel-http's NOTES.md rule 1. Rule 126's last line is not set to "Closed" |
| G | bug |  | closed | 2026.10.26.7019 (#10262, test/str_append_binary_encoding.rb); never had a workaround |
| H | bug | 77 | closed | 2026.10.27.7020 (#10415, test/block_forward_value_class.rb); test/db_with_value.rb uses `DB.with`'s own value |
| I | bug |  | closed | 2026.11.04.7026 (#10735, #10786; test/object_array_constant_array_new.rb, test/object_array_constant_path_array_new.rb); never had a workaround |
| J | bug |  | closed | 2026-11-23, #249: withdrawn as not a Spinel behaviour. lib/sp_fiber_ctx.h requires the runtime and the program both to be built with AddressSanitizer, and the report came from a program built with it linked to a runtime built without it. Never had a workaround |
| K | bug | 78 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r78_puts_nil_io.rb and rechecks/nil_only_puts_openssl.rb print CRuby's result. Upstream: matz/spinel#11129 (8ec94a54ee, test/poly_io_puts_print_string_local.rb), in the pin. `Logger#write_now` writes with `@io.write` (cybertrain/logger.rb, rule 78) |  |
| L | constraint | 22 | settled: documented upstream in docs/thread.md (da4485a580): a main that only joins counts among `SPINEL_WORKERS`, so such a program is given N+1, which is what `Application.spinel_workers` (cybertrain/application.rb) does |  |
| M | bug | 83 | fixed upstream, workaround still in place: matz/spinel#11193 (820b9a6a6e, packages/pty/test/pty_stdout_written_through.rb), in the pin; `Console.run` flushes after its banner and every prompt (cybertrain/console.rb, rule 83) |  |
| N | bug |  | passes (run), no workaround: its program prints CRuby's result. Upstream: matz/spinel#11184 (test/hash_return_follows_late_widened_ivar.rb) and #11219 (test/late_hash_widen_holders.rb), in the pin |  |
| O | bug | 72 | passes (run), workaround still in place: `TCPSocket.new` with `connect_timeout:` raises IO::TimeoutError when the time is up. Upstream: matz/spinel#11183 (acd880f6d2, test/tcp_socket_connect_timeout_unanswered.rb), in the pin. cybertrain/net/socket.rb connects with `connect_nonblock`, which it needs for the request's deadline under both runtimes |  |
| P | bug |  | passes (run), workaround still in place: against a peer that accepts and never answers the handshake, or stops during a read, Net::HTTP ends in the timeout set, and other threads run meanwhile at `SPINEL_WORKERS=1`. Upstream: matz/spinel#11095 (dcc46945c2, packages/net/test/net_https_open_timeout.rb), in the pin. `HttpClient` does its own handshake and reads on cybertrain/net/socket.rb, for its deadline and its address policy. No rule |  |
| Q | bug | 86 | closed | 2026-12-27: `inclusion:` / `exclusion:` and `numericality: { in: }` take a Range of Integer, Float, String, Date or Time ends, either end open (cybertrain/validator.rb; test/validators.rb, test/model_declarations_rails.rb), as `where(col: a..b)` has since 2026-12-26 (cybertrain/relation.rb, test/relation_rails_where.rb). Fixed upstream by matz/spinel#10998 (test/time_range.rb) and #11639 (test/range_boxed_any_ends_is_range.rb), in the pin |
| R | bug | 70, 81, 89 | rules 81 and 89: passes (run), workaround still in place: rechecks/2026.11.15.7033/r81_rescue_relative.rb, r89_rescue_gone.rb and r89_rescue_missing.rb print CRuby's result, and a `rescue` arm naming an undefined constant raises NameError from the arm as under CRuby. Upstream: rule 89's shape by matz/spinel#11650 (test/rescue_path_undefined_constant_raises.rb, with #11689 and #11690), in the pin; no commit or test was found for rule 81's same-name module. Rule 70: passes (run on matz/spinel master, 2026-12-23: test/db_transaction_api.rb with the alias put back); no commit or test was found for its module alias. cybertrain/generator/job_scan.rb names only classes the program defines, and rescued classes are spelled from the top (cybertrain/console.rb, cybertrain/template/interpreter.rb) |  |
| S | bug | 90 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r90_yield_arg.rb prints CRuby's result. Upstream: matz/spinel#11643 (test/yield_argument_runs_block_once.rb), in the pin. cybertrain/cache.rb's fetch family assigns `computed = yield` before the cast |  |
| T | bug | 91 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r91_exit_thread.rb prints CRuby's result. Upstream: matz/spinel#10978 (2bad8cbc76, test/thread_exit_raises_in_main.rb), in the pin. The feed supervisor signals through `Background.feeds_failed?` and the feeds role's main thread returns the status (cybertrain/roles/feeds.rb) |  |
| U | bug | 93 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r93_def_in_block.rb prints CRuby's result. Upstream: matz/spinel#11683 (test/def_in_block_never_run.rb, rule 93's program), in the pin. gen writes a concern's `class_methods` as `def self.x` plus a forwarder from a copy whose block is blank (cybertrain/generator/concerns_emitter.rb) |  |
| V | bug | 96 | passes (run), workaround still in place: with `time.strftime(pattern)` put back into `Strftime.walk_fields`, a program that requires the whole framework formats a Time and a Date with a built pattern (matz/spinel master ba6f1402b with the fixes of saeki-mototsune/spinel#27, 2026-12-23; the pin was not run). matz/spinel#11784 (test/poly_builtin_arm_string_arg_not_answer.rb), sent from this project for the `fmt(time, pattern)` shape, is in the pin. `Strftime.walk` (cybertrain/strftime.rb) is what `time_tag_strftime` and `I18n.l` call |  |
| W | bug | 97 | fixed upstream, workaround still in place: the pin carries matz/spinel#11801, whose test (test/proc_reader_reach_skips_unrelated_appender.rb) is W's call shape, and #11860. W was never reduced, and examples/blog was not rebuilt without the copy, so `Component` still passes `"#{@name}"` (cybertrain/component.rb) |  |
| X | bug | 94 | passes (run), no workaround: `Runner.run` (cybertrain/generator/runner.rb) holds both scans of app/controllers and hands them to both emitters, the shape that did not converge, and examples/blog's bin/gen.rb compiles with no convergence warning (2026-12-23, as V's run). No commit that fixes X's shape was found |  |
| Y | bug | 82 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r82_module_ivar_lambda.rb prints CRuby's result. Upstream: matz/spinel#11800, whose test (test/class_body_ivar_lambda_param.rb) is Y's program, in the pin. The framework makes its stored lambdas in methods (cybertrain/views.rb, cybertrain/assets.rb) |  |
| Z | bug | 88 (111 narrows it) | passes (run), workaround still in place: rechecks/2026.11.15.7033/r88_stored_block_override.rb prints CRuby's result. Upstream: no commit with Z's program as its test was found. Block-only methods stay off the base classes (cybertrain/model.rb and the sites that cite rule 88) |  |
| AA | cost |  | fixed upstream, workaround still in place: matz/spinel#12745 (test/closure_cells_at_capture.rb), in the pin, makes a method's closure cells where a closure takes them, except where a cell is used another way, a rescue's setjmp is held, or a capture is filled inside an expression that uses it elsewhere. The while loops in cybertrain/i18n.rb, cybertrain/template/helpers.rb and cybertrain/template/interpreter.rb stay; cell counts were not measured on the pin |  |
| AB | bug | 80 | documented upstream: docs/FFI.md (matz/spinel#11803, #11857) says a `blocking: true` call holds its worker's green threads and offers `offload: true`, which CyberTrain's waiting SQLite calls (cybertrain/db/sqlite_ffi.rb) and cybertrain/storage/vips.rb use. Run: rechecks/2026.11.15.7033/r80_ffi_blocking.rb and r80_ffi_none.rb print `ticks=1` at `SPINEL_WORKERS=1` in three runs of three and `ticks=10` at 2, and r80_ffi_offload.rb prints `ticks=10` at both; `Socket.getaddrinfo` does not hold the worker (other threads ran through a 1.5 s lookup at `SPINEL_WORKERS=1`), as #12712, in the pin, has it run on an offload thread. In the framework, built on the pin: an aggregate, `CREATE TABLE ... AS` and `VACUUM INTO` left other threads running at `SPINEL_WORKERS=1`, and a read whose later rows are slow stopped them, since a read's steps after the first are plain calls (rule 80) |  |
| AC | bug | 49 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r49_decode.rb prints CRuby's result and decodes in 1, 2 and 4 ms. Upstream: matz/spinel#11786 (test/uri_decode_non_ascii.rb, which checks the result and not the time), in the pin. spinel-http's `Query.decode` decodes between escapes by byte (rule 49) |  |
| AD | bug | 52 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r52_byteindex.rb, rechecks/differing/invalid_utf8.rb and rechecks/invalid_utf8_shapes.rb print CRuby's result. Upstream: matz/spinel#11787, whose test test/string_byteindex_char_boundary.rb holds the item's own line, in the pin. spinel-http validates request text up front with `Query.utf8!` |  |
| AE | bug | 47, 53, 54 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r54_superclass.rb, and rechecks/exception_shapes.rb and rescue_shapes.rb, print CRuby's result. Upstream: no commit or test was found that makes `superclass` answer for a package's exception class. spinel-http's `ClientError::CLIENT_FAULTS` and script/check-client-faults stay |  |
| AF | bug | 100 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r100_float_round.rb prints CRuby's result. Upstream: matz/spinel#11770 (test/float_round_n_boxed_tie.rb), in the pin. `Cast.round_digits` (cybertrain/cast.rb) rounds on the digits of `Float#to_s` |  |
| AG | bug |  | passes (run), workaround still in place: its program prints `Errno::EADDRINUSE`; a privileged port was not tried. Upstream: 69fb73d001, a master commit with no pull request of its own (test/tcp_server_port_in_use.rb), in the pin; the privileged-port case (EACCES) has no upstream test. spinel-http's `Server#bind_listener` and `privileged_denied?` stay |  |
| AH | bug |  | not a Spinel behaviour, never had a workaround: Spinel writes these Floats as the json generator does, on purpose (6975e5797a, matz/spinel#7796, packages/json/test/json_float_format.rb), in the pin; the difference recorded was with CRuby 3.3's json. A candidate for withdrawal |  |
| AI | cost | 101 | passes (run), workaround still in place: spikes/phase4b/locale_hash.rb compiles in 3.1 s and locale_hash_split.rb in 6.6 s, so the split costs time there instead of saving it; not measured in an application. Upstream: matz/spinel#14760, in the pin, builds a large typed literal from static tables when its String leaves are frozen literals (src/codegen_expr.c, src/repr.c); its test has no String=>String Hash, and which path locale_hash.rb's literal takes was not looked at. Locale tables are written as fill methods (cybertrain/generator/locales_emitter.rb) |  |
| AJ | bug | 104 | passes (run), workaround still in place: rechecks/2026.11.15.7033/r104_builtin_superclass.rb and r104_builtin_variants.rb, and rechecks/builtin_superclass_no_module.rb and builtin_superclass_with_module.rb, print CRuby's result. Upstream: matz/spinel#11443 (7d36f11960, test/class_of_builtin_value_ancestry.rb), in the pin. `ExceptionLineage::BUILTIN_PARENTS` stays (cybertrain/exception_lineage.rb) |  |
| AK | cost |  | upstream unknown: neither a fix nor a documented limit was found; the item rests on the measurement on 2026.11.04.7026 with spikes/phase5/bundle_suite.sh |  |
| AL | cost | 108 | passes (run), workaround still in place: `spin build` compares the files the program loads (matz/spinel#18235) and leaves gen alone after a change to another file. CyberTrain still checks the binary itself (`ToolBinary.fresh?`, cybertrain/cli/tool_binary.rb): it also decides between gen compiled and gen interpreted, and records its inputs before the build, so an edit during one is seen |  |
| AM | constraint | 107 | settled: documented upstream in docs/limitations.md: a release build's backtrace is the raise point's frame alone (0bfa57e3a2, in the pin), and `--debug`, or `-g` at -O0 or -O1, gives the full one. Run, from a small program (not spikes/phase5/backtrace.rb): a release build keeps the frame that raised (`file:line:in 'Class#method'`, a `Hash#fetch` error's included) and has none for a builtin's own error (`nil.foo`, `Array#fetch`, `Integer()`); see design.md D163. A class-form test is named by the line of its `test` call (cybertrain/test/bundle/common.rb) |  |
| AN | bug | 109 | passes (run), workaround still in place: spikes/phase5/nil_default_time.rb prints CRuby's result. Upstream: matz/spinel#11447 (5e4acba267, test/nil_default_time_param.rb), in the pin. The `NO_EXPIRES` default in spinel-http and the `Cast.time_or_nil` calls in cybertrain/cookie_jar.rb stay |  |
| AO | bug | 110 | passes (run), workaround still in place: spikes/phase5/case_nullable_temp.rb compiles and prints CRuby's result. Upstream: matz/spinel#12334 (5f9e81dfc, test/case_nilable_subject_next_method.rb), in the pin. Rule 110's if chains stay (cybertrain/logger.rb, cybertrain/middleware/request_id.rb, cybertrain/test/html_reader.rb) |  |
| AP | bug | 117 | passes (run), workaround still in place: spikes/phase5/queue_in_array.rb prints CRuby's result. Upstream: no upstream test takes a Queue from an Array of Queues (matz/spinel#11747 tests only an element of a mixed Array). test/logger_scope.rb passes each Queue as a parameter |  |
| AQ | bug | 116 | passes (run), workaround still in place: spikes/phase5/stringio_threads.rb prints CRuby's result in six runs of six. Upstream: matz/spinel#12783 (packages/stringio/test/stringio_threads_write.rb), in the pin. `Logger::LOCK` stays (cybertrain/logger.rb) |  |
| AR | bug | 122 | passes (run), workaround still in place: spikes/rechecks/differing/require_in_regex.rb prints CRuby's result. Upstream: in the pin requires come only from the parse tree's call nodes (`sp_load_call`, src/spinel_parse.c), and the inline load model is gone (1151b431d); no upstream test holds a require inside a regex literal. test/gen_jobs.rb's split keyword stays |  |
| AS | bug | 123 | passes (run), no workaround: spikes/rechecks/differing/env_nonliteral_key.rb, built with the framework on 2026.12.21.20492, prints `set: 0.0.0.0` as expected. Upstream: the side channel the generated C showed (`sp_strbuf_read_pub` setting `_sp_ret_strbuf`) is removed by d509dadcc2 (matz/spinel#12115), in the pin; no test covers the shape. Nothing in CyberTrain works around it |  |
| AT | bug | 112 | closed | 2026-11-27: 2026.11.27.7037 (matz/spinel#12626, test/file_instance_stat_reads_descriptor.rb). `CLI::BuildLock#same_file?` (cybertrain/cli/build_lock.rb) takes `f.stat`, with no `IO.for_fd` |
| AU | bug | 52 | closed | 2026-11-27: 2026.11.27.7037 (matz/spinel#12625, test/strip_invalid_utf8_raises.rb); never had a workaround. Rule 52 stays for AD |
| AV | bug | 17 | closed | 2026-11-27: 2026.11.27.7037 (matz/spinel#12630, test/class_read_before_header_raises.rb); never had a workaround. Rule 17's advice, an order CRuby accepts, is how the framework is written |
| AW | bug | 27 | closed | 2026-11-27: 2026.11.27.7037 (matz/spinel#12629, test/socket_bytes_append_incompatible.rb); never had a workaround. Framing by byte stays in rule 27 as advice |
| AX | bug |  | not a Spinel behaviour, never had a workaround: Spinel's json is 2.18.0, the version CRuby 4.0 bundles, whose parser does not count an innermost empty Array or Object either; the difference recorded was with CRuby 3.3.6's json 2.7.2. A candidate for withdrawal |  |
| AY | bug | 124 | closed | 2026-11-27: 2026.11.27.7037 (matz/spinel#12628, test/yield_block_const_void_call_poly_slot.rb). `Console.unknown_model` and `unknown_record` (cybertrain/console.rb) end in their `raise`; test/console.rb's case "an unknown model or record raises through a rescuing caller" covers the plain form |
| AZ | cost | 125 | passes (run), workaround still in place: its programs stay near 4 MB of peak RSS, the `clone` shape included. Upstream: matz/spinel#12115 for `Symbol#to_s`, #12166 for `.freeze` of a String made at run time, and #12784 for `String#clone` of a frozen String, the only one with a test (test/string_clone_frozen_collected.rb), all in the pin. `Cybertrain::Key.string_of` stays |  |
| BA | bug |  | fixed upstream, no workaround: matz/spinel#12782 (1a0ca2563, test/thread_spawn_birth_file_not_rooted.rb), in the pin; `sp_Thread_spawn_fiber_at` (lib/sp_sched.c) does not root the file name. The program is spikes/rechecks/2026.11.15.7033/ba_thread_birth_file.rb, under AddressSanitizer with `SPINEL_GC_THRESHOLD_KB=1` |  |
| BB | bug | 80 | passes (run), no workaround: spikes/rechecks/2026.11.15.7033/bb_offload_stale_byte.rb leaves no pipe holding a byte through 1,000,000 instant calls (it was stopped at its time limit). Upstream: matz/spinel#12929 (6d13736c1, test/ffi_offload_wake_byte.rb, tightened by #13016), in the pin; lib/sp_sched.c drains the wake byte before the pipe goes back to the pool. Rule 80's offloaded SQLite waits depend on the fix |  |
| BC | bug | 127 | fixed upstream, workaround still in place: commit 8719400b's test/polymorphic.rb, with the generator in it, builds in 38 s on matz/spinel master 16360dc5d and prints its snapshot (run, 2026-12-23); it did not end on 2026.12.07.16714. Which commit fixed it was not looked for. The generator check stays in test/polymorphic_gen.rb, which design.md D143 wants apart |  |
| BD | bug |  | passes (run), workaround still in place: spikes/rechecks/2026.12.14.16721/bd_offload_idle_count.rb prints `bad=0` on 2026.12.26.20500 (matz/spinel#17177). CyberTrain's busy handler still hands its pool thread back every millisecond (cybertrain/db/sqlite_ffi.rb, cybertrain/db/sqlite/connection.rb; design.md D175): the pool has a cap, and the log line of a long wait is written between two slices; no rule |  |
| BE | bug | 2 | closed; blocks take their receiver as an argument as before (rule 2) | 2026.12.26.20500 (matz/spinel#18203, test/class_body_block_ivar_instance_exec.rb); never had a workaround |
| BF | bug | 128 | closed; a generated STI subclass still defines its own `create`, `create!` and `from_row`, for Ruby's own lookup (design.md D222) | 2026.12.26.20500 (matz/spinel#18206, test/super_into_mixin_value_classes.rb, and #18614 beside #18205, test/super_cmethod_calls_override.rb); test/model_sti.rb |
| BG | bug | 129 | closed | 2026.12.26.20500 (matz/spinel#18149, test/empty_hash_default_any_key_group_converges.rb): `Notifications.instrument` (cybertrain/notifications.rb) writes into its payload itself; test/current_notifications.rb |
| BH | cost |  | closed | 2026.12.26.20500 (matz/spinel#17744, #17749); never had a workaround. Measured on master 364cf7a41 (2026-12-23), not on the pin |
| BI | bug |  | closed | 2026.12.26.20500 (matz/spinel#18231, test/hash_literal_undefined_constant_value.rb); never had a workaround |
| BJ | bug | 130 | closed | 2026.12.26.20500 (matz/spinel#18551, test/file_p_special_file.rb): the generator asks `File.file?` for the files of public/ (cybertrain/generator/public_emitter.rb); test/gen_public.rb |
| BK | bug | 131 | closed | 2026.12.26.20500 (matz/spinel#18585, test/gsub_hash_binary_bytes.rb): the generator's byte literals give `gsub` a Hash (cybertrain/generator/public_emitter.rb); test/gen_public_compiles.rb |
| BL | bug | 132 | half fixed: the text of a `warn` with `uplevel:` is mapped on 2026.12.26.20500 (matz/spinel#18730), and CyberTrain no longer rewrites it. `--file-prefix-map` still leaves the build machine's directory in the load path, in the table of files a `require` by a computed name can find and in the directory a computed `require_relative` starts from: paths the program looks files up by at run time, which the option's help does not name. `cybertrain build --static` rewrites those three in the C (cybertrain/cli/static_build.rb) |  |
| BM | constraint |  | settled: by design since matz/spinel#18235 (tools/spin_e2e.sh, `testedit`), in 2026.12.26.20500. A plain `spin build` or `spin run` compiles again after a build with flags of its own, such as `-- --incremental`; before, it took that binary as up to date. The development loops make the record of an incremental build read as the plain one's (`SpinStamp`, cybertrain/spin_stamp.rb; test/spin_stamp.rb) |  |
| BN | bug | 133 | closed | @@TAG@@ (matz/spinel#21763 and #21764): `RequestList` defines neither `<<` nor `deconstruct` (cybertrain/request_list.rb); test/params_rails.rb |
| BO | bug | 134 | closed | @@TAG@@ (which change fixed it was not looked for): never had a workaround. Active Support's methods stand on `Enumerable` and not on `Array` (design.md D285) |
| BP | bug | 135 | closed | @@TAG@@ (matz/spinel#19805): `ActiveRecord::Base` and ApplicationRecord stay classes of their own (design.md D267) |
| BQ | constraint | 136 | closed | @@TAG@@ (which change fixed it was not looked for): never had a workaround. A relation still has no `lazy`; `to_a.lazy` does it (design.md D137) |
| BR | bug | 137 | closed | @@TAG@@ (which change fixed it was not looked for): `TypedRelation#select` has no `return` for its type (cybertrain/relation/typed.rb); test/relation_enumerable.rb |
| BS | bug | 138 | closed | @@TAG@@ (matz/spinel#21761): `to_json` of a record and of a relation still takes `**given`, which it hands to the model's own `as_json` (cybertrain/model.rb, relation/records.rb) |
| BT | bug | 139 | closed | @@TAG@@ (matz/spinel#21765): Relation has no `add_records__calc` of its own (cybertrain/relation/grouped.rb); test/relation_calculations.rb |
| BV | bug | 141 | closed | @@TAG@@ (which change fixed it was not looked for): never had a workaround in the framework |
| BW | bug | 145 | closed | @@TAG@@ (matz/spinel#21762): `FormObject` has no `record_invalid__form` (cybertrain/form_object.rb); test/form_objects.rb |
| BX | bug | 146 | closed | @@TAG@@ (which change fixed it was not looked for): gen still writes the names out: it reads them itself, those of `validates(*KEYS)` too (cybertrain/generator/form_scan.rb) |
| BY | constraint | 147 | closed | @@TAG@@ (matz/spinel#21766): gen still copies each migration of Rails, for the version, `disable_ddl_transaction!`, `def self.up` and the connection (cybertrain/generator/rails_migration.rb) |
| rule 1 | constraint | 1 | settled: documented in docs/limitations.md: a computed `send` reaches only names the program spells. Run: a computed `send`, `respond_to?`, `instance_variable_get`, `const_get` and `method_missing` match CRuby in small programs, rechecks/dispatch_shapes.rb and define_method_shapes.rb print CRuby's output, and `define_method` with a computed name in an instance method is refused; there is no `eval` and no `ripper`. Rule 1 stays as the framework's policy: cybertrain/ calls none of those methods with a computed name |  |
| rule 2 | constraint | 2 | settled: run: rechecks/2026.11.15.7033/r02_instance_exec_stored.rb compiles and prints `7`: a stored block handed to `instance_exec` reaches the receiver's methods, but an instance variable in it reads nil (BE). docs/limitations.md (the `binding` row) documents NotImplementedError for a `self` read nested in a block an `instance_exec` runs that the compiler cannot trace. The framework hands the receiver to its stored blocks as an argument |  |
| rule 3 | bug | 3 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb prints CRuby's output. Upstream: 1ba7c1432b (issue #4514, test/subclass_only_method_with_args.rb), in the pin. The base stubs stay (`def read_attribute(name) = nil`, cybertrain/model.rb) |  |
| rule 4 | bug | 4 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb section 4 prints CRuby's output. Upstream: no commit found. The String-keyed class registries stay (cybertrain/model.rb) |  |
| rule 5 | constraint | 5 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb section 5 prints CRuby's output. Upstream: no commit found, and no Spinel document names it. The subclass wrappers of cybertrain/relation/typed.rb stay |  |
| rule 6 | bug | 6 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb section 6 prints CRuby's output. Upstream: no commit found. CyberTrain stores lambdas and makes no Method objects |  |
| rule 7 | bug | 7 | passes (run), workaround still in place: rechecks/type_shapes.rb section 7 prints CRuby's output. Upstream: no commit found. Generated models assign Times through `Cast.time_or_nil` (cybertrain/generator/models_emitter.rb) |  |
| rule 8 | bug | 8 | passes (run), workaround still in place: rechecks/type_shapes.rb section 8 prints CRuby's output. Upstream: no commit found. Retired in part (1.5): the `when Time` arms that come first stay where they have a body of their own (cybertrain/dev/error_page.rb, cybertrain/console/printer.rb) |  |
| rule 9 | bug | 9 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output, and unseeded `[]` and `{}` in a controller built with the framework answer what CRuby would. Upstream: no commit found. The seeded-and-emptied containers that cite rule 9 are throughout cybertrain/ (for example cybertrain/relation.rb, cybertrain/mailer.rb) |  |
| rule 10 | bug | 10 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output. Upstream: no commit found. The distinct framework-internal names that cite rule 10 stay (cybertrain/migration.rb, cybertrain/template/ast.rb, cybertrain/template/inode.rb, cybertrain/params.rb) |  |
| rule 11 | cost | 11 | upstream unknown; the generated C was not read on the pin. The typed sentinels that cite rule 11 stay (cybertrain/cast.rb, cybertrain/relation.rb, cybertrain/generator/model_validation.rb) |  |
| rule 12 | bug | 12 | passes (run), workaround still in place: rechecks/value_shapes.rb prints CRuby's output, and `k, v = split` in a controller built with the framework answers what CRuby would. Upstream: matz/spinel's tests of `k, v = s.split("=", 2)` (test/issue_3164.rb, test/issue_2927.rb) are older than 2026.09.12, where rule 12 was seen. The indexing stays (cybertrain/db/sqlite/cli.rb) |  |
| rule 13 | constraint | 13 | settled: documented in docs/limitations.md: String literals are frozen by design, with no opt-out (a `# frozen_string_literal: false` comment is ignored with a warning). CyberTrain builds its buffers with `+""`, and the text `cybertrain new` writes (cybertrain/cli/templates.rb) tells applications to |  |
| rule 14 | bug | 14 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output. Upstream: no commit found. The element-by-element comparison stays (cybertrain/template/interpreter.rb) |  |
| rule 15 | bug | 15 | documented upstream: docs/FFI.md declares an `ffi_buffer` static, one buffer for the whole program, so threads that use it as an out-parameter share it. CyberTrain mallocs an out-parameter per call (cybertrain/db/sqlite_ffi.rb, cybertrain/storage/vips.rb). No program under spikes/ |  |
| rule 16 | record | 16 | settled: ordinary Ruby (1.3) |  |
| rule 17 | bug | 17 | see AV |  |
| rule 18 | bug | 18 | passes (run), workaround still in place: rechecks/value_shapes.rb prints CRuby's output, and `@@hits` in a controller built with the framework answers what CRuby would. Upstream: 7349e06dff (PR #6048, test/cvar_reopen_body.rb), in the pin. Module-level ivars stay in place of `@@` variables (cybertrain/db/base.rb, cybertrain/config.rb, cybertrain/logger.rb and others) |  |
| rule 19 | bug | 19 | passes (run), workaround still in place: rechecks/io_shapes.rb (`STDOUT` and `STDERR`) prints CRuby's output. Upstream: bdd828902a (issue #6158, test/io_poly_print_puts.rb, with `$stdout` and a StringIO), in the pin. `Logger` keeps `@io` StringIO-or-nil and writes to `STDOUT` on its own branch (cybertrain/logger.rb) |  |
| rule 20 | bug | 20 | passes (run), workaround still in place: rechecks/socket_bare_readpartial.rb prints CRuby's output. Upstream: 1e0dba06f4 (#4528, test/socket_readpartial_idle_thread_gc.rb), in the pin. `wait_readable` before each `readpartial` stays either way: its nil return is the idle timeout (cybertrain-hotwire's cybertrain/stream/websocket_server.rb, cybertrain/test/receiver.rb) |  |
| rule 21 | bug | 21 | passes (run), workaround still in place: rechecks/socket_shapes.rb prints CRuby's output. Upstream: no commit found. Sockets reach threads through method parameters (cybertrain/websocket.rb, cybertrain/telemetry.rb, cybertrain-hotwire's cybertrain/stream/poller.rb, cybertrain/test/receiver.rb) |  |
| rule 23 | constraint | 23 | settled: documented: `spin test --regen` writes snapshots from a CRuby run, and the binary's merged stdout and stderr are compared with them (tools/spin.rb, docs/spin.md). FFI tests take their snapshot from the binary through script/regen-snapshot |  |
| rule 24 | constraint | 24 | settled: documented in docs/limitations.md: a call to a method the program never defines is refused at compile time. Tests require cybertrain/test themselves |  |
| rule 26 | bug | 26 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output. Upstream: matz/spinel#7251 (a31952810a, test/attr_op_write_value.rb), in the pin. Rule 26 is a writing rule and names no code |  |
| rule 27 | bug | 27 | see AW |  |
| rule 28 | bug | 28 | passes (run), workaround still in place: rechecks/io_shapes.rb prints CRuby's output. Upstream: matz/spinel#5502 (a54fd58bb4, test/uri_decode_bad_escape.rb), in the pin. Malformed escapes are refused through spinel-http's `Query.decode_valid` (test/router.rb) |  |
| rule 29 | bug | 29 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output. Upstream: no commit found. `each_key` in cybertrain/html.rb and `name_in?` in cybertrain-hotwire's cybertrain/stream.rb stay |  |
| rule 30 | bug | 30 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb prints CRuby's output. Upstream: no commit found. `Controller::DEFAULT_STATUS` stays (cybertrain/controller.rb, test/controller_status.rb) |  |
| rule 31 | bug | 31 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb prints CRuby's output. Upstream: no commit found. The framework calls `block.call(self)` in place of `yield self` (cybertrain/controller.rb) |  |
| rule 32 | bug | 32 | passes (run), workaround still in place: rechecks/rescue_shapes.rb prints CRuby's output. Upstream: no commit found. Rescues stay in plain methods that take the block as a Proc (cybertrain/scheduler.rb, cybertrain/websocket.rb, cybertrain/http/json_body.rb) |  |
| rule 33 | bug | 33 | closed in spikes/NOTES.md, and a39414338a (refs matz/spinel#7797, test/json_error_hierarchy.rb), in the pin, makes the JSON errors StandardErrors. The two-class clause is in the code: `JsonBody.parse` (cybertrain/http/json_body.rb) writes `rescue JSON::ParserError, StandardError`, with a comment that JSON::ParserError is not a StandardError under Spinel. Run: `rescue StandardError` around `JSON.parse("{")` in a controller built with the framework on 2026.12.21.20492 rescues the error | 2026-11-21: test/json_rescue_background.rb and test/cast_types.rb (`parse_json`) raise a `JSON::ParserError` into a plain `rescue StandardError` |
| rule 34 | bug | 34 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output, and a controller method built with the framework that answers nil, a String or an Integer answers what CRuby would. Upstream: no commit found. Each method name keeps one return type (`row_offset` in cybertrain/pagination.rb, `tag_attributes` in cybertrain/html.rb, and others) |  |
| rule 35 | bug | 35 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output. Upstream: no commit found. The writes stay in `Session#csrf_token!` and the `flash_payload` methods (cybertrain/session.rb) |  |
| rule 36 | bug | 36 | passes (run), workaround still in place: a program that requires the whole framework and wires no middleware builds and runs (2026-12-23, as V's run). The rule was never reduced. The test programs that require the framework exercise every middleware they require (test/application.rb, test/health.rb, test/template_integration.rb, test/db_integration.rb) |  |
| rule 37 | cost | 37 | upstream unknown; the generated C was not read on the pin. `Controller.status_code` (cybertrain/controller.rb) keeps the status in a typed local with `.to_i` on every branch |  |
| rule 38 | record | 38 | settled: ordinary Ruby (1.3); cybertrain/migration.rb keeps `assign_exec` public |  |
| rule 39 | bug | 39 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output. Upstream: no commit found. `SafeString#+` (cybertrain/html.rb) builds its result in two steps |  |
| rule 40 | bug | 40 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb prints CRuby's output. Upstream: cef493e200 (#4529, test/poly_call_user_call_arity_shadow.rb), in the pin. Entry points stay named `helper_call` and `feature_middleware` (cybertrain/template/helpers.rb, cybertrain/feature.rb) |  |
| rule 41 | bug | 41 | passes (run), workaround still in place: rechecks/type_shapes.rb section 41 prints CRuby's output. Upstream: no commit found. The whole-framework test programs and script/check-reserved-names stay |  |
| rule 42 | bug | 42 | passes (run), workaround still in place: rechecks/dispatch_shapes.rb prints CRuby's output. Upstream: 1bb3b777b5 (PR #5197, test/proc_param_default_and_kwarg_escape.rb) and bf46f83b7e (PR #6104, test/proc_literal_through_poly_slot.rb), in the pin. gen hands the resolver over through `Gen::Routes.url_resolver` (cybertrain/generator/routes_emitter.rb), and cybertrain/application.rb tells applications not to pass a lambda literal as `url_resolver:` |  |
| rule 43 | bug | 43 | passes (run), workaround still in place: rechecks/type_shapes.rb prints CRuby's output. Upstream: 8ec905291d (test/attr_write_boxed_dispatch.rb) is older than 2026.09.12, where rule 43 was seen. Generated models keep `attr_writer`, but for normalized, date and datetime columns, whose writers are `def`s (cybertrain/generator/models_emitter.rb, test/gen_models.rb) |  |
| rule 44 | bug | 44 | passes (run), workaround still in place: rechecks/rescue_shapes.rb section 44 prints CRuby's output. Upstream: no commit found. `DB.transaction` blocks have no `break` or `return` (cybertrain/db/pool.rb, cybertrain/db/sqlite/connection.rb) |  |
| rule 45 | bug | 45 | passes (run), workaround still in place: rechecks/rescue_shapes.rb prints CRuby's output. Upstream: no commit found. Rescues stay in plain, non-yielding methods (cybertrain/db/migrator.rb and the other sites that cite rules 32 and 45) |  |
| rule 46 | bug | 46 | passes (run), workaround still in place: rechecks/exception_shapes.rb and type_shapes.rb print CRuby's output, and endless recursion raises SystemStackError on the main thread and on another. Upstream: no commit found for the namespace and Hash-literal parts; thread stacks are documented in docs/thread.md: 256 KB by default, set by `SPINEL_FIBER_STACK`, and an overflow raises SystemStackError. `MAX_RENDER_DEPTH = 12` (cybertrain/template/limits.rb) and the Hash seeds stay; the depth at which nested renders overflow was not measured on the pin |  |
| rule 48 | bug | 48 | passes (run), no workaround: rechecks/json_error_shapes.rb prints CRuby's output, and spikes/rechecks/differing/rescue_from_json_error.rb, built with the framework on 2026.12.21.20492, prints its five lines. Upstream: a39414338a (refs matz/spinel#7797, test/json_error_hierarchy.rb, which uses the constant as a value but has no `rescue klass` and no class-body `rescue_from`), in the pin. The Controller rescues StandardError and hands the error to `rescue_with_handler` (cybertrain/controller.rb) |  |
| rule 50 | bug | 50 | passes (run), workaround still in place: rechecks/rescue_shapes.rb, which holds rule 50's own shape (set in the rescue clause), prints CRuby's output. Upstream: fb8ba1cc5a (#6552, test/setjmp_local_volatile.rb, a local set in the `begin` and read in the `ensure`), in the pin. The yielding transaction methods use a rescue and no `ensure` (cybertrain/db/sqlite/connection.rb, cybertrain/db/pool.rb) |  |
| rule 51 | bug | 51 | passes (run), workaround still in place: rechecks/container_shapes.rb, which holds a small form of both halves, prints CRuby's output. Upstream: no commit found; never reduced from test/router.rb. One key type, Symbols, per program (cybertrain/model/bulk_writes.rb, test/router.rb, test/config_settings.rb) |  |
| rule 55 | bug | 55 | passes (run), workaround still in place: rechecks/container_shapes.rb, which holds the three appends, prints CRuby's output. Upstream: e19bcf258b, in the pin, covers only Array elements reached through a parameter or a block. test/router.rb does not assert an append through a `Params` reader |  |
| rule 60 | bug | 60 | passes (run), workaround still in place: rechecks/value_shapes.rb (`append_after_slice` included) prints CRuby's output. Upstream: the interpolation half by 8dfe4be8ce (#4634, test/format_interp_binary.rb), in the pin; no commit found for the strlen copy into a loop's append buffer. Such locals start as `+""` and are filled with `<<` (cybertrain/http/parameter_filter.rb, cybertrain-hotwire's cybertrain/stream/websocket_server.rb) |  |
| rule 61 | bug | 61 | closed; a39414338a, in the pin, gives JSON::NestingError its CRuby parents up to StandardError (test/json_error_hierarchy.rb). cybertrain/error_reporter.rb cites rule 61 for a thread an exception escapes possibly skipping its `ensure` | 2026-11-21: no rescue under `cybertrain/` names `JSON::NestingError`; test/json_rescue_background.rb and test/cast_types.rb (`parse_json`) raise a `JSON::NestingError` into a plain `rescue StandardError` |
| rule 62 | bug | 62 | passes (run), workaround still in place: rechecks/openssl_dispatch.rb prints CRuby's output. Upstream: 7cdf4824d2 (refs #4816, test/poly_string_builtin_under_user_name.rb), in the pin. The fresh `to_s` locals (cybertrain/router.rb, cybertrain/mailer.rb) and test/openssl_dispatch.rb stay |  |
| rule 63 | bug | 63 | passes (run), workaround still in place: a small program of the shape the rule describes prints CRuby's result. Upstream: no commit found; matz/spinel#12430's per-scope slots, the nearest change, have no test of this shape. Test programs name each block's locals apart (test/test_html.rb, test/assertions.rb) |  |
| rule 64 | bug | 64 | fixed upstream, workaround still in place: da29fd2ccf (#4864, test/cvar_gc_root.rb), in the pin; objects stay out of `@@` variables (cybertrain/logger.rb, cybertrain/test.rb), and test/harness_gc.rb stays |  |
| rule 66 | bug | 66 | passes (run), workaround still in place: a small program of the shape the rule describes prints CRuby's result. Upstream: the buffer-append half by matz/spinel#8259 (9d1db5c45b, test/strbuf_accumulator_lent.rb), in the pin; no commit found for the `def name` half. `TimeZone#zone_name` (cybertrain/time_zone.rb) and the buffer habits stay |  |
| rule 67 | bug | 67 | passes (run), workaround still in place: a small program of the shape the rule describes prints CRuby's result. Upstream: no commit found; 65e078b748 (test/poly_dispatch_yield_method.rb) was already in 2026.09.12, where this failed. Pooled connections take the plain transaction methods (cybertrain/db/base.rb) |  |
| rule 68 | bug | 68 | passes (run), workaround still in place: a small program of the shape the rule describes prints CRuby's result. Upstream: no commit found. `DB.with` stays yielding (cybertrain/db/pool.rb), and tests hoist such loops into methods (test/db_transaction_api.rb) |  |
| rule 69 | bug | 69 | passes (run), workaround still in place: rechecks/block_call_shapes.rb prints CRuby's output. Upstream: no commit or test has its shape. The one-level form stays (`DB.run_transaction` in cybertrain/db/base.rb, `Controller#run_action` in cybertrain/controller.rb) |  |
| rule 71 | bug | 71 | upstream unknown: an inference fact, not a miscompile. `Cast.hash` and `Cast.array` (cybertrain/cast.rb) copy into seeded containers |  |
| rule 72 | bug | 72 | passes (run), workaround still in place: rechecks/outbound_socket_shapes.rb prints CRuby's output. Upstream: `Socket#bind` and `#connect` with a sockaddr (matz/spinel#9762, test/socket_bind_connect_sockaddr.rb), `IPSocket.getaddress` (#9456, test/ipsocket_getaddress.rb), Socket::ResolutionError (#9539, test/socket_resolution_error.rb), `connect_nonblock` with a sockaddr (e00edfba54), Errno messages (#12470) and `Addrinfo` resolving a host name (45a267d797), all in the pin; `connect_timeout:` is O, and the openssl package notes were not looked up. cybertrain/net/socket.rb keeps its destructuring of getaddrinfo entries and its SO_ERROR connect; the probe is spikes/rechecks/outbound_socket_shapes.rb |  |
| rule 73 | bug | 73 | passes (run), workaround still in place: a small program of the shape the rule describes prints CRuby's result. Upstream: no commit found. `Config#initialize` (cybertrain/config.rb) assigns every ivar itself |  |
| rule 74 | bug | 74 | passes (run), workaround still in place: a small program of the shape the rule describes prints CRuby's result. Upstream: 7dd772b721 (PR #6970, test/const_lookup_ancestors_on_collision.rb), in the pin. The test receivers write `Receiver::MAX_LINE_BYTES` (cybertrain/test/http_receiver.rb, cybertrain/test/websocket_receiver.rb) |  |
| rule 75 | bug | 75 | closed | 2026.11.04.7026 (28ddc0a761, test/kernel_spawn_bare.rb): `Process.spawn` and `Process.wait` in cybertrain/main.rb and test/rate_limit_store.rb |
| rule 76 | constraint | 76 | settled: Spinel resolves constants as CRuby does, warning at compile time and raising NameError when the code is reached (src/analyze_scope.c, src/codegen_expr.c). Code outside module Cybertrain writes `Cybertrain::DB` |  |
| rule 79 | bug | 79 | closed; upstream, matz/spinel#11137 (test/yield_block_raises_str_store.rb, which holds the rule's program) is in the pin | 2026-11-21: spikes/rechecks/2026.11.15.7033/r79_raise_block.rb prints `["b"]` on 2026.11.15.7033 as under CRuby; test/console.rb's case "an unknown model or record raises through a rescuing caller" writes the shape the plain way |
| rule 84 | refusal by design | 84 | settled ("A refusal of a never-reached class-method call"): a call to a class method no class defines is refused at compile time (`CR_NOMETHOD`, src/call_plan.h and src/codegen_util.c; test/collect/refusals.expected), and docs/limitations.md documents `--defer-refusals`. script/preview-e2e checks the refusal |  |
| rule 85 | record | 85 | settled: a form that works (1.3) |  |
| rule 87 | record | 87 | settled: a form that works (1.3) |  |
| rule 92 | refusal by design | 92 | upstream unknown ("A refusal inside a block that never runs"). Run: rechecks/2026.11.15.7033/r92_concern_keeps_block.rb, which keeps its `included` block, is refused, and r92_concern_refusal.rb, which drops it, builds. Read: matz/spinel#11683 (c35b0d2426, in the pin) leaves out a block handed to a method that never uses its block, but its test (test/def_in_block_never_run.rb) checks defs, not the rule's refused call, and nothing upstream speaks to an `included` that keeps its block. The no-op stubs (cybertrain/active_support.rb) and the blanked concern copies (cybertrain/generator/concerns_emitter.rb) stay |  |
| rule 95 | record | 95 | settled: a form that works (1.3): `binding.local_variable_get` with a literal name such as `:if` (docs/limitations.md, test/binding_lvget.rb) |  |
| rule 98 | constraint | 98 | settled: spin does not compile a C file Spinel wrote inside a package tree and prints a warning (tools/spin.rb, aad659e64e, #4362, tested in tools/spin_e2e.sh); probe output is written outside the package |  |
| rule 99 | record | 99 | settled: ordinary Ruby (1.3); `Relation#dup` (cybertrain/relation/typed.rb, test/relation_dup.rb) |  |
| rule 102 | record | 102 | settled: a form that works (1.3) |  |
| rule 103 | record | 103 | settled: a form that works (1.3) |  |
| rule 105 | constraint | 105 | settled: docs/limitations.md documents the build-time refusal of a provably undefined call (20a06d01c9); that `1.month` compiles to a run-time NoMethodError once some class defines `month` rests on spikes/phase5/durations_month.rb and spikes/phase5/durations_month.rb |  |
| rule 106 | record | 106 | settled: a form that works (1.3) |  |
| rule 111 | record | 111 | settled: a form that works (1.3); it narrows Z |  |
| rule 113 | record | 113 | settled: a form that works (1.3) |  |
| rule 114 | bug | 114 | closed; test/logger_scope.rb still meets through Queues | 2026.12.26.20500 (matz/spinel#18223, test/sleep_zero_yields_turn.rb); never had a workaround in the framework |
| rule 115 | record | 115 | settled: a measurement (1.3) |  |
| rule 118 | record | 118 | settled: how a thread test is written (1.3) |  |
| rule 119 | record | 119 | settled: a form that works (1.3) |  |
| rule 120 | constraint | 120 | settled: `spin test` reuses a test binary whose mtime is newer than every input (tools/spin.rb, #3202), as docs/internals/spin.md section 5 documents |  |
| rule 121 | record | 121 | settled: a form that works (1.3) |  |

## Everything on main, in one place

The pin is 2026.12.21.20494 (`Cybertrain::SPINEL_TAG`). The matz/spinel
sources were read at a67486ba6e (2026-12-22), and the programs named in
"Status by rule", "Run on 2026-12-22", were run, as the top of this
document says. "Item register" has the state of every row.

This section is the index by what a reader asks:

1. what CyberTrain does today because of something Spinel does;
2. what a change in Spinel would give CyberTrain in speed;
3. every Spinel bug known here, and where it stands.

The "Upstream" columns use these words:

- **Passes (run)**: the item's program, run, prints CRuby's result. What
  the reading found upstream follows. The workaround stays until one pull
  request removes it, as for "Fixed".
- **Still there (run)**: the item's program, run, still shows the
  behaviour.
- **Fixed**: a matz/spinel commit and a test of the item's shape are
  ancestors of the pin (read), and the item's program was not run. A row that is fixed upstream and still has
  its workaround in the framework is "fixed upstream, workaround still in
  place": the workaround stays until one pull request removes it, marks the
  rules in spikes/NOTES.md and sets the row in "Item register".
- **Documented**: Spinel's own documents (docs/limitations.md, docs/FFI.md,
  docs/thread.md and others) give the behaviour as the design.
- **Not found**: no matz/spinel commit or test of the shape was found, so
  the upstream state is unknown.
- **Open**: the pin's code, read, still has the behaviour.
- **Last recorded on** a named build: the last run of the item's program,
  in spikes/rechecks, was on that build, and it was not run on 2026-12-22.

Letters are the items of this document; numbers after "rule" are
spikes/NOTES.md's. The items stand where they were found, so the letters do
not run in order through the document.

### 1. What CyberTrain does today because of Spinel

#### 1.1 Items worked around in the framework

| Item | What Spinel does | What CyberTrain does about it, and where | Upstream |
| --- | --- | --- | --- |
| 1 (rules 58, 65) | A generated `new` frees a String only its argument holds; a call's result is not rooted while a later argument allocates | `SafeString.of` (html.rb, component.rb); the String bound to a local before `new` (db/migrator.rb, cron.rb, cli/toolchain.rb, cli/authentication.rb); both rules are Permanent | Not found for the generated-new shape; rule 65's argument-list shape is held by #8842 (test/path_call_args_rooted.rb) |
| Z (rule 88) | A stored block called with a base-class receiver runs the base class's method, not the subclass's override, when the block stands before the override's `def` in the subclass body | No method that only stored blocks call has a stub on its base class (model.rb's `counter_cache_*`, a job's `run_job`); `respond_to`, `content_security_policy` and the Turbo Stream builder run their block at once instead of storing it (format_collector.rb, controller.rb, cybertrain-hotwire's template/turbo_stream_builder.rb, generator/jobs_emitter.rb, mailer/later.rb) | Passes (run): rechecks/2026.11.15.7033/r88_stored_block_override.rb; upstream not found |
| Y (rule 82) | A lambda literal written into a module-body ivar keeps Integer parameters, and is called with garbage | Every lambda kept in module state comes from a method: `Views.default_url_resolver`, `default_helpers_builder`, `default_component_builder` and `Assets.empty_resolver` (views.rb, assets.rb) | Passes (run): rechecks/2026.11.15.7033/r82_module_ivar_lambda.rb; fixed, #11800 (test/class_body_ivar_lambda_param.rb); workaround still in place |
| S (rule 90) | A `yield` passed as an argument runs the block twice when blocks differ in type | `computed = yield` before the cast in `Cache.fetch`, `fetch_hash`, `fetch_array` and `fetch_int` (cache.rb) | Passes (run): rechecks/2026.11.15.7033/r90_yield_arg.rb; fixed, #11643 (test/yield_argument_runs_block_once.rb); workaround still in place |
| R (rules 81, 89; 70) | A `rescue` arm Spinel cannot resolve matches by its last segment, or the whole `begin` swallows the exception | A rescued class is spelt from the top (`rescue Cybertrain::Template::SyntaxError`, console.rb, template/interpreter.rb); the generated `run_job` names only classes the program defines (generator/job_scan.rb) | Passes (run) for rules 81 and 89: rechecks/2026.11.15.7033/r81_rescue_relative.rb, r89_rescue_gone.rb and r89_rescue_missing.rb; rule 89 fixed, #11650 with #11689 and #11690 (test/rescue_path_undefined_constant_raises.rb); not found for rule 81's same-name module shape; rule 70's module alias not found and not run; workaround still in place |
| U (rule 93) | A `def` inside a block that never runs defines the method on the code around it | gen writes a concern's `class_methods` as `def self.x` plus a forwarder, from a copy of the concern whose block is blank (generator/concerns_emitter.rb) | Passes (run): rechecks/2026.11.15.7033/r93_def_in_block.rb; fixed, #11683 (test/def_in_block_never_run.rb); workaround still in place |
| Rule 92 | A block that never runs is compiled, and an implicit-self call in it is refused | `ActiveSupport::Concern` defines a no-op for each declaration and drops the `included` block (active_support.rb); gen loads each concern from a copy in `gen/concerns/` with its `included` and `class_methods` blocks blanked (generator/concerns_emitter.rb); Permanent | Still there (run): the program that keeps its `included` block is refused, the one that drops it builds. Not found: #11683 leaves out a block handed to a method that never uses its block, but its test checks `def`s, not the refused call; nothing upstream speaks to a block that is kept |
| V (rule 96) | `strftime` with a pattern built at run time returns the pattern | `Strftime.walk` calls `strftime` with a literal per directive, for `time_tag`'s `format:` and `I18n.l` (strftime.rb, template/helpers.rb, i18n.rb) | Passes (run, 2026-12-23), with the plain call put back; workaround still in place |
| W (rule 97) | An ivar String passed to a stored lambda is refused | `Component` passes `"#{@name}"`, a fresh local (component.rb) | Fixed, #11801 (test/proc_reader_reach_skips_unrelated_appender.rb, W's call shape) and #11860; workaround still in place. W was never reduced, and the blog was not rebuilt without the copy |
| T (rule 91) | `exit` on a thread other than main ends only that thread | The feed supervisor sets `Background.feeds_failed?` and the `feeds` role's main thread returns the status (background/supervisor.rb, roles/feeds.rb) | Passes (run): rechecks/2026.11.15.7033/r91_exit_thread.rb; fixed, #10978 (test/thread_exit_raises_in_main.rb); workaround still in place |
| K (rule 78) | `puts` on a nil-only receiver does not compile with the TLS layer in the program | `Logger#write_now` calls `@io.write` (logger.rb) | Passes (run): rechecks/2026.11.15.7033/r78_puts_nil_io.rb and rechecks/nil_only_puts_openssl.rb; fixed, #11129 (test/poly_io_puts_print_string_local.rb); workaround still in place |
| M (rule 83) | `gets` on STDIN does not show a partial STDOUT line first | `Console.run` flushes after the banner and every prompt (console.rb) | Fixed, #11193 (packages/pty/test/pty_stdout_written_through.rb); workaround still in place |
| O (rule 72) | `TCPSocket.new` ignores `connect_timeout:` | `Net::TcpStream` connects with `connect_nonblock`, `wait_writable` and `SO_ERROR` (net/socket.rb); the connect form also serves the per-request deadline | Passes (run): `connect_timeout:` raises IO::TimeoutError when the time is up; fixed, #11183 (test/tcp_socket_connect_timeout_unanswered.rb); the connect form stays for the deadline |
| P | Net::HTTP's TLS handshake and reads are not bounded by its timeouts | `HttpClient` does the handshake and every read itself, with bounded waits; the client also holds the deadline and address policy (http_client.rb, net/socket.rb) | Passes (run): a silent TLS peer ends in the timeout set, and other threads run meanwhile at `SPINEL_WORKERS=1`; fixed, #11095 (packages/net/test/net_https_open_timeout.rb); `HttpClient` stays for the deadline and the address policy |
| L (rule 22) | An explicit `SPINEL_WORKERS=N` counts main, which a server keeps waiting | `Application.spinel_workers` hands Spinel `workers + 1` above 1 (application.rb; roles/server.rb, roles/worker.rb, roles/feeds.rb); Permanent | Documented, docs/thread.md (da4485a580) |
| 5 (a) | The full-collection cadence falls to every collection for a server's request garbage | `SPINEL_GC_FULL_INTERVAL=8` in the Dockerfile `cybertrain new` writes (cli/templates.rb) and in examples/blog/Dockerfile | Fixed, #12747 (test/gc_full_cadence_request_garbage.rb); the setting is still in place and whether it is still needed was not measured on the pin |
| AB (rule 80) | A foreign call holds its OS worker, and the green threads that share it, for as long as it runs | The SQLite calls that can wait for a lock (`sqlite3_prepare_v2`, `cybertrain_sqlite_prepare_at`, `sqlite3_exec`, `cybertrain_sqlite_step_waiting`) are `offload: true`, as is a call in storage/vips.rb; the busy handler waits in C on the pool thread (db/sqlite_ffi.rb) | Documented, docs/FFI.md (`offload: true` is the way out). Run: `blocking: true` and no option still hold the worker, `offload: true` does not, and `Socket.getaddrinfo` does not (#12712); a SQLite read whose later rows are slow holds it, since those steps are plain calls |
| AC (rule 49) | `URI.decode_www_form_component` is quadratic on non-ASCII text | spinel-http's `Query.decode` copies the text between escapes by byte and hands the library only the runs of `%XX` (spinel-http v0.4.0, query.rb) | Passes (run): rechecks/2026.11.15.7033/r49_decode.rb, in 1, 2 and 4 ms; fixed, #11786 (test/uri_decode_non_ascii.rb); workaround still in place |
| AD (rule 52) | `String#byteindex` accepts an offset inside a character | spinel-http's `Query.utf8!` validates request text once, up front, and an invalid sequence is `QueryMalformed`, a 400; nothing rescues `IndexError` | Passes (run): rechecks/2026.11.15.7033/r52_byteindex.rb, rechecks/differing/invalid_utf8.rb and invalid_utf8_shapes.rb; fixed, #11787 (test/string_byteindex_char_boundary.rb); workaround still in place |
| AE (rules 54; 47, 53) | `Class#superclass` on a package's exception class is NoMethodError | Client faults are listed by full name in `ClientError::CLIENT_FAULTS` (spinel-http's client_error.rb, matched in controller.rb), and `script/check-client-faults` checks the list under CRuby | Passes (run): rechecks/2026.11.15.7033/r54_superclass.rb, rechecks/exception_shapes.rb and rescue_shapes.rb; upstream not found |
| AF (rule 100) | `Float#round(n)` on a Float narrowed by a `case` rounds the binary product | `Cast.round_digits` rounds on the digits of `Float#to_s`, and `NumberHelper` never calls `Float#round` (cast.rb, number_helper.rb) | Passes (run): rechecks/2026.11.15.7033/r100_float_round.rb; fixed, #11770 (test/float_round_n_boxed_tie.rb); workaround still in place |
| AG | `TCPServer.new` on a port in use raised `Errno::ECONNREFUSED` | spinel-http's `Server#bind_listener` rescues `Errno::EADDRINUSE` and `Errno::ECONNREFUSED` and raises `PortInUse`, and `privileged_denied?` tells a privileged port apart | Passes (run): its program prints `Errno::EADDRINUSE` (a privileged port was not tried); fixed, 69fb73d001 (test/tcp_server_port_in_use.rb), a direct commit; the privileged-port case has no upstream test; workaround still in place |
| AA | A method that holds a block allocates a heap cell for each captured local | `while` loops in `Interpreter#eval_expr` and `#eval_args`, `Helpers#nested_url` and `Helpers.check_locals`, and `I18n.plural_forms_at?` (template/interpreter.rb, template/helpers.rb, i18n.rb) | Fixed, #12745 (test/closure_cells_at_capture.rb): the cells are made where a closure is built, except where a cell is used another way or a rescue's setjmp is present; workaround still in place, and the cell counts were not measured on the pin |
| AI (rule 101) | A large String-to-String Hash literal constant is one long C function that cc takes long to build (a cost, not a wrong result) | gen/locales.rb and cybertrain/locales/bundled.rb fill their Hash through `fill_<kind>_NN` methods (generator/locales_emitter.rb) | Passes (run): spikes/phase4b/locale_hash.rb compiles in 3.1 s and locale_hash_split.rb in 6.6 s, so the split costs time there; not measured in an application. #14760 builds a large typed literal from static tables when its String leaves are frozen literals (src/codegen_expr.c, src/repr.c); workaround still in place |
| AJ (rule 104) | `Class#superclass` on Ruby's own exception classes is NoMethodError once the program requires json, uri or stringio, or defines a module | `ExceptionLineage::BUILTIN_PARENTS` (exception_lineage.rb) | Passes (run): the rule 104 programs of rechecks/2026.11.15.7033/ and rechecks/builtin_superclass_*.rb; fixed, #11443 (test/class_of_builtin_value_ancestry.rb); workaround still in place |
| AL (rule 108) | `spin run gen` rebuilt `bin/gen` when a `.rb` of the package was newer | `build/bin/gen` is run as it is when `ToolBinary.fresh?` says it matches its recorded inputs (cli/build.rb, cli/tool_binary.rb) | Passes (run); fixed, matz/spinel#18235. The check stays: it also chooses between gen compiled and gen interpreted, and sees an edit made during a build |
| AM (rule 107) | A release build's `e.backtrace` is the raise point's frame alone; `--debug` gives frames | A failing test is named by its `test` line (cybertrain/test/bundle/common.rb) | Documented, docs/limitations.md (0bfa57e3a2). Run: a release build keeps the frame that raised and has none for a builtin's own error (`nil.foo`); design.md D163 |
| AN (rule 109) | A parameter defaulting to nil that a caller gives a plain Time is compiled as a non-nullable Time | spinel-http's `Cookies.serialize` defaults `expires:` to `NO_EXPIRES`; framework callers pass `Cast.time_or_nil(...)` (cookie_jar.rb) | Passes (run): spikes/phase5/nil_default_time.rb; fixed, #11447 (test/nil_default_time_param.rb); workaround still in place |
| AO (rule 110) | A statement `case` on a plain Integer, compiled after a statement `case` on a nullable Integer in another method, can take its temporary number and not compile | `if` chains in logger.rb, middleware/request_id.rb and cybertrain/test/html_reader.rb | Passes (run): spikes/phase5/case_nullable_temp.rb; fixed, #12334 (test/case_nilable_subject_next_method.rb); workaround still in place |
| AP (rule 117) | `pop(timeout:)` on a Queue that was put in an Array is compiled as `Array#pop` | No Queue is kept in an Array; a test passes each Queue as a parameter (test/logger_scope.rb) | Passes (run): spikes/phase5/queue_in_array.rb; upstream not found: #11747 tests a mixed Array's element, not an Array of Queues |
| AQ (rule 116) | Threads on several workers writing one StringIO with no lock corrupt the heap | Every Logger writes under `Logger::LOCK` (logger.rb; test/logger_threads.rb) | Passes (run): spikes/phase5/stringio_threads.rb, six runs of six; fixed, #12783 (packages/stringio/test/stringio_threads_write.rb); workaround still in place |
| AR (rule 122) | A regex literal holding a require-shaped text is read as a require | A program that scans source for requires builds the keyword from pieces (test/gen_jobs.rb, `REQ_LINE`) | Passes (run): rechecks/differing/require_in_regex.rb; upstream not found: requires come from the parse tree's call nodes (src/spinel_parse.c), and no upstream test holds a require inside a regex literal |
| AS (rule 123) | `ENV[name]` with a key held in a variable answers the key in a program that requires two framework files | No new read with such a key is added; `ENV[name]` in config.rb is unguarded | Passes (run): rechecks/differing/env_nonliteral_key.rb, built with the framework, prints `set: 0.0.0.0`; the side channel the item's C showed is removed by d509dadcc2 (#12115), and no test covers the shape |
| BC (rule 127) | Not reduced | test/polymorphic.rb leaves the generator check to test/polymorphic_gen.rb | Fixed upstream after 2026.12.07.16714 (run on master, 2026-12-23); workaround still in place |
| BD | A pool thread woken for an offloaded call stayed counted idle until it ran, so the pool added a thread only when none was idle | The busy handler hands its pool thread back after `CYBERTRAIN_BUSY_SLICE_NS` (1 ms) and the Connection calls again (db/sqlite_ffi.rb, db/sqlite/connection.rb) | Passes (run); fixed, #17177. The slices stay for the pool's cap and for the log of a long wait (design.md D175) |

#### 1.2 Rules kept as written

Each row is a rule of spikes/NOTES.md with its workaround in the framework.
A pull request that removes one has to show the framework's own shape
compiling without it ("When the pinned Spinel changes" in spikes/NOTES.md).
Until then new code follows the rule. "Passes (run)" names the program
that printed CRuby's result in the run of 2026-12-22; "Last recorded" names
the build on which a rule's program last printed its expected output where
it was not run then.

| Rule | What Spinel does | What CyberTrain does, and where | Upstream |
| --- | --- | --- | --- |
| 3 | A base-class method calling a method only subclasses define crashes the compiler | Abstract stubs on `Cybertrain::Model` and the other bases (model.rb's `read_attribute`, template/helper_object.rb) | Passes (run): rechecks/dispatch_shapes.rb; fixed, 1ba7c1432b (issue #4514, test/subclass_only_method_with_args.rb); stubs kept |
| 4 | An inherited class method called as `self.class.foo` binds `self` to the base class | Class-level registries are keyed by a String model name (model.rb's `TRANSACTIONAL_MODELS`) | Passes (run): rechecks/dispatch_shapes.rb; upstream not found |
| 5 | A base method returning `self` is typed as the base | The per-model Relation subclass wraps the base setters (relation/typed.rb, generator/attachment_emitter.rb); Permanent | Passes (run): rechecks/dispatch_shapes.rb; upstream not found; Spinel documents no such limitation |
| 6 | A `Method` object kept in an Array or a Hash | Callbacks are stored as lambdas; cybertrain/ makes no `Method` object | Passes (run): rechecks/dispatch_shapes.rb; upstream not found |
| 7 | A Time assigned to a nil-initialised ivar reads back as `Time.at(0)` | `Cast.time_or_nil` for datetime attributes (cast.rb, generator/models_emitter.rb, generator/attributes_emitter.rb) | Passes (run): rechecks/type_shapes.rb; upstream not found |
| 8 | `when Array` matches a Time | `when Time` first where the arm has a body of its own (console/printer.rb, dev/error_page.rb) | Passes (run): rechecks/type_shapes.rb; upstream not found |
| 9 | An ivar given `[]` or `{}` in `initialize` and filled with `<<` or `[]=` | Containers are seeded and then emptied (mailer.rb, relation.rb, validator.rb and about 20 other files) | Passes (run): rechecks/type_shapes.rb, and unseeded `[]` and `{}` in a controller built with the framework; upstream not found: #8790, 06198e716f, 43c4baf72f and #16268 are nearby shapes |
| 10, 34 | One method name on unrelated classes with different return types changes every dispatch of that name on a boxed receiver | Distinct names (pagination.rb's `row_offset`, html.rb's `tag_attributes`, template/ast.rb, params.rb and others); `script/check-reserved-names` | Passes (run): rechecks/type_shapes.rb, and a controller method built with the framework that answers nil, a String or an Integer; upstream not found |
| 11 | A local set to nil and later given a String or Integer takes the whole method onto the boxed path | Typed sentinels (cast.rb's `month_at` returns -1, relation.rb, generator/model_validation.rb) | Not found; a cost, so the generated C was not read on the pin |
| 12 | `k, v = s.split("=", 2)` | Indexing the Array (db/sqlite/cli.rb) | Passes (run): rechecks/value_shapes.rb, and `k, v = split` in a controller built with the framework; upstream not found: the tests upstream that use the form are older than 2026.09.12, where it was seen |
| 13 | String literals are frozen | Buffers are built with `+""` (about 340 uses; cli/templates.rb tells applications to) | Documented, docs/limitations.md: frozen String literals with no opt-out are Spinel's design (matz, 2026-12-14); permanent |
| 14 | `include?` on a polymorphic receiver with a polymorphic argument | Element-by-element comparison (template/interpreter.rb) | Passes (run): rechecks/type_shapes.rb; upstream not found |
| 15 | A static `ffi_buffer` out-parameter is shared by all threads | A `malloc`ed 8-byte pointer per call (db/sqlite_ffi.rb, storage/vips.rb) | Documented, docs/FFI.md: an `ffi_buffer` is one static buffer for the whole program |
| 18, 64 | A module's `@@x` miscompiled, and was not a GC root | Module-level `@x` with `def self.x` accessors; no `@@` in cybertrain/ (db/base.rb, config.rb, logger.rb and others; test/harness_gc.rb) | Passes (run): rechecks/value_shapes.rb for 18, and `@@hits` in a controller built with the framework (64 was not run); fixed, 7349e06dff (#6048, test/cvar_reopen_body.rb) and da29fd2ccf (test/cvar_gc_root.rb); workaround still in place |
| 19 | `STDOUT` and a `StringIO` cannot share one call site | `Logger` keeps `@io` nil or a StringIO and writes to `STDOUT` on a separate branch (logger.rb) | Passes (run): rechecks/io_shapes.rb; fixed, bdd828902a (issue #6158, test/io_poly_print_puts.rb); workaround still in place |
| 20 | `readpartial` without `wait_readable` is a blocking `read(2)` that holds the OS worker | `wait_readable(timeout)` before each `readpartial`; its nil return is the idle timeout (cybertrain-hotwire's stream/websocket_server.rb, cybertrain/test/http_receiver.rb, cybertrain/test/receiver.rb) | Passes (run): rechecks/socket_bare_readpartial.rb; fixed, 1e0dba06f4 (issue #4528, test/socket_readpartial_idle_thread_gc.rb); the wait stays for its timeout |
| 21 | A socket passed as a `Thread.new` argument loses its type | A socket reaches its thread through a method parameter the block captures (websocket.rb, telemetry.rb, cybertrain-hotwire's stream/poller.rb, cybertrain/test/receiver.rb) | Passes (run): rechecks/socket_shapes.rb; upstream not found |
| 26 | `obj.attr += x` in a block, proc or lambda | The rule is a writing rule; no code is named | Passes (run): rechecks/type_shapes.rb; fixed, #7251 (test/attr_op_write_value.rb) |
| 28 | `URI.decode_www_form_component` decodes a malformed escape silently | `Query.decode_valid` (spinel-http) refuses a malformed escape (test/router.rb) | Passes (run): rechecks/io_shapes.rb; fixed, #5502 (test/uri_decode_bad_escape.rb); workaround still in place |
| 29 | `String#include?` with a polymorphic argument beside a `to_s` class, or a boxed key from `each { \|k, v\| }` | `each_key` (html.rb) and a loop of `==` (`name_in?` in cybertrain-hotwire's stream.rb) | Passes (run): rechecks/type_shapes.rb; upstream not found |
| 30 | A call from a stored block does not widen the callee's parameter: a Symbol arrives as its internal id | `Controller::DEFAULT_STATUS` (controller.rb; test/controller_status.rb) | Passes (run): rechecks/dispatch_shapes.rb; upstream not found |
| 31 | `yield self` in a base-class method called on subclass instances | `block.call(self)` (controller.rb, generator/routes_dsl.rb) | Passes (run): rechecks/dispatch_shapes.rb; upstream not found |
| 32, 45 | A `rescue` in a yielding method called from nested blocks does not compile or run | Rescues live in plain methods that take the block as a Proc (scheduler.rb, websocket.rb, router.rb, http/json_body.rb, db/migrator.rb and others) | Passes (run): rechecks/rescue_shapes.rb; upstream not found |
| 33, 48 | `JSON::ParserError` is not a `StandardError`; the constant is not a value | `Controller#run_action` rescues `StandardError` and hands the error to `rescue_with_handler` (controller.rb); http/json_body.rb writes `rescue JSON::ParserError, StandardError` | Passes (run): rechecks/json_error_shapes.rb, rechecks/differing/rescue_from_json_error.rb built with the framework, and `rescue StandardError` around `JSON.parse("{")`; fixed, a39414338a (refs #7797, test/json_error_hierarchy.rb); rule 33 is marked Closed in spikes/NOTES.md while the two-class clause is in the code |
| 35 | `obj[k] = v` on an object received as a parameter behind a chain of `call(env)` objects does nothing | The mutation is a typed instance method (`Session#csrf_token!`, session.rb) | Passes (run): rechecks/type_shapes.rb; upstream not found; never reduced |
| 36 | Requiring a middleware whose `#call` is never reached miscompiles unrelated files | Every program that requires the framework exercises the stack it requires (test/application.rb, test/health.rb, test/template_integration.rb, test/db_integration.rb) | Passes (run, 2026-12-23): a program that requires the whole framework and wires no middleware builds and runs |
| 37 | A Symbol-keyed Integer Hash constant read with a polymorphic key is boxed | `Controller.status_code` keeps the status in a typed local with `.to_i` on every branch (controller.rb) | Not found; a cost |
| 39 | A `case` whose branches both build a value-type object that travels only as a keyword argument | `SafeString#+` builds its result in two steps (html.rb) | Passes (run): rechecks/type_shapes.rb; upstream not found |
| 40 | A user `call` of another arity shadows `Proc#call` | Distinctive entry-point names: `helper_call`, `app_helper_call`, `feature_helper_call`, `feature_middleware` (template/helpers.rb, feature.rb) | Passes (run): rechecks/dispatch_shapes.rb; fixed, cef493e200 (#4529, test/poly_call_user_call_arity_shadow.rb); names kept |
| 41 | One accessor name with two types in files that never meet stops the compiler | Test programs that require the whole framework (test/template_integration.rb and others); `script/check-reserved-names` | Passes (run): rechecks/type_shapes.rb; upstream not found |
| 42 | A lambda literal passed as a keyword argument is not marked escaping | The URL resolver is returned by a method (`Gen::Routes.url_resolver`, generator/routes_emitter.rb); lambdas are passed positionally (assets.rb, console.rb) | Passes (run): rechecks/dispatch_shapes.rb; fixed, #5197 (test/proc_param_default_and_kwarg_escape.rb) and #6104 (test/proc_literal_through_poly_slot.rb); workaround still in place |
| 43 | A `def x=` on one class beside `attr_accessor :x` on another, with a boxed receiver | Generated models write plain `attr_writer`, but for normalized, date and datetime columns, whose writers are `def`s (generator/models_emitter.rb; test/gen_models.rb) | Passes (run): rechecks/type_shapes.rb; upstream not found; 8ec905291d is older than the build where it was seen |
| 44 | `break` out of a block whose yield is inside `begin`/`rescue`; `return` in a block given to a yielding method | The block of `DB.transaction` does not `break` or `return`; a flag takes its place (db/pool.rb, db/sqlite/connection.rb) | Passes (run): rechecks/rescue_shapes.rb; upstream not found |
| 46 | `Class#name` without the namespace; small thread stacks; a Hash literal of Strings typed String-valued | `MAX_RENDER_DEPTH = 12` (template/limits.rb); seeded Hashes (cast.rb, params.rb); full-name comparison (cybertrain/test/assertions.rb) | Passes (run): rechecks/exception_shapes.rb and type_shapes.rb, and endless recursion raises `SystemStackError` on the main thread and on another; small stacks are documented, docs/thread.md (256 KB by default, `SPINEL_FIBER_STACK`); not found for the other two parts |
| 50 | A local written in a rescue clause is lost when read after a setjmp | A `rescue` and no `ensure` in the yielding transaction methods (db/sqlite/connection.rb, db/pool.rb) | Passes (run): rechecks/rescue_shapes.rb; fixed, fb8ba1cc5a (issue #6552, test/setjmp_local_volatile.rb); workaround still in place |
| 51 | One method called with Symbol and String keys mis-dispatches the `key.to_s` in it | One key type per program: Symbols (model/bulk_writes.rb, test/router.rb) | Passes (run): rechecks/container_shapes.rb; upstream not found; never reduced |
| 55 | An in-place `<<` on a String read out of a Hash through a reader does not reach the stored String | test/router.rb does not assert such an append | Passes (run): rechecks/container_shapes.rb; upstream not found |
| 57 (item 7) | A `Mutex#synchronize` on every request stalls requests for seconds at `SPINEL_WORKERS=2` | No lock on the request path (template/helpers.rb's `Helpers.route_key`); templates are parsed at boot (`Engine.embedded`); development serves on one worker (`Application.serving_workers`) | Not found; never reduced and not retried on the pin |
| 60 | A String local appended to in a loop is a `strlen`-copied buffer; an interpolation of a binary String loses bytes after a NUL | Such a local starts as `+""` and is filled with `<<` (http/parameter_filter.rb, cybertrain-hotwire's stream/websocket_server.rb) | Passes (run): rechecks/value_shapes.rb; the interpolation half is fixed, #4634 (test/format_interp_binary.rb); not found for the loop buffer |
| 62 | A Ruby method named like a String builtin changes every dispatch of that name on a boxed receiver | Fresh `to_s` locals (router.rb, mailer.rb); `SafeString::EMPTY` (html.rb); test/openssl_dispatch.rb | Passes (run): rechecks/openssl_dispatch.rb; fixed, 7cdf4824d2 (issue #4816, test/poly_string_builtin_under_user_name.rb); workaround still in place |
| 63 | Locals of one name in sibling top-level blocks share a type | Test programs name each block's locals apart (test/test_html.rb, test/assertions.rb) | Passes (run): a small program of the rule's shape; upstream not found; #12430 gives each block's locals a slot of their own, with other shapes tested |
| 66 | A String local appended to directly loses what a helper appended; an instance method named `name` breaks `.class.name` on a boxed receiver | `TimeZone#zone_name`; the dialects avoid `name` (time_zone.rb, db/sqlite/dialect.rb); buffers are filled only through helpers | Passes (run): a small program of the rule's shape; the append half is fixed, #8259 (test/strbuf_accumulator_lent.rb); not found for the `name` half |
| 67 | A yielding method on a receiver taken out of a SizedQueue in a block is NoMethodError | Plain `begin!`, `commit!`, `rollback!` on pooled connections (db/base.rb, db/sqlite/dialect.rb) | Passes (run): a small program of the rule's shape; upstream not found: 65e078b748 is older than the build where it was seen |
| 68 | A Proc block reads a parameter of an enclosing block nested in another block | `DB.with` stays a yielding method (db/pool.rb); loops are hoisted into methods (test/db_transaction_api.rb) | Passes (run): a small program of the rule's shape; upstream not found |
| 69 | `block.call` under `ensure` or `rescue`, or a Proc passed two levels down | `DB.transaction` hands its block one level down to `run_transaction`; `Controller#process` calls `run_action` (db/base.rb, controller.rb) | Passes (run): rechecks/block_call_shapes.rb; upstream not found |
| 71 | A narrowed value returned from `case v when Hash` is not typed | `Cast.hash` and `Cast.array` copy into a seeded container (cast.rb) | Not found |
| 72 (rest) | `Socket.getaddrinfo` answers an empty list for an unresolvable name; `Addrinfo`, `IPSocket.getaddress`, `Socket#bind(sockaddr)` | `Socket.getaddrinfo` with destructured block parameters; `connect_nonblock` and `SO_ERROR` (net/socket.rb) | Passes (run): rechecks/outbound_socket_shapes.rb; fixed: #9762, #9456, #9539 and #11183, each with a test; the openssl package notes were not looked up; workaround still in place |
| 73 | An ivar first assigned in a helper called by `initialize` is typed `sp_RbVal` and read as a keyword default | `Config#initialize` assigns every ivar itself (config.rb) | Passes (run): a small program of the rule's shape; upstream not found |
| 74 | A constant a superclass defines is not found when another class defines the same name | The test receivers spell `Receiver::MAX_LINE_BYTES` (cybertrain/test/http_receiver.rb, cybertrain/test/websocket_receiver.rb) | Passes (run): a small program of the rule's shape; fixed, #6970 (test/const_lookup_ancestors_on_collision.rb); workaround still in place |

#### 1.3 Behaviour of Spinel the framework is built around

Nothing is asked for these, and a Spinel release does not retire them. They
are listed so that they are not mistaken for the rows above.

| What Spinel is | What CyberTrain does |
| --- | --- |
| A computed `send` reaches only the names the program spells (rule 1; documented in docs/limitations.md; run: a computed `send`, `respond_to?`, `instance_variable_get`, `const_get` and `method_missing` match CRuby in small programs, and `define_method` with a computed name in an instance method is refused); a stored block handed to `instance_exec` compiles and reaches the receiver's methods, but an instance variable in it reads nil without an error (rule 2, BE, run) | Blocks take their receiver (`before_action { \|c\| ... }`); names dispatch through generated `case` tables; no call of `send`, `public_send`, `respond_to?`, `instance_variable_get` or `const_get` with a computed name in cybertrain/ or exe/ |
| D (rule 25): `String#to_i` raises `RangeError` past 2**63-1 in the default mode (run: rechecks/2026.11.15.7033/r25_to_i.rb); documented in docs/int-overflow.md and docs/limitations.md | Digits are length-checked before `to_i` (`HttpClient.content_length`, config/settings.rb, session.rb, sse.rb, cybertrain-hotwire's stream/endpoint.rb) |
| B (rule 59): an `ffi_source` fragment declares what it calls, and an undeclared call is a build error (#10255); documented in docs/FFI.md | `extern` declarations in db/sqlite_ffi.rb |
| Rule 23: `spin test --regen` writes a snapshot from a CRuby run; rule 24: a call to a method the program never defines is refused at compile time | `script/regen-snapshot` takes an FFI test's snapshot from the binary; a test requires `cybertrain/test` itself |
| Rule 98: spin refuses a C file Spinel wrote inside a package tree (tools/spin.rb) | Probe output is kept outside the package |
| Rule 120: spin reuses a test binary whose mtime is newer than every input (tools/spin.rb, docs/internals/spin.md) | A package's sources are not changed while its compile runs; `build/test/<name>` is deleted to force a rebuild |
| Rule 84: a call to a class method that no class in the program defines is refused at compile time (src/codegen_util.c, test/collect/refusals.expected) | A program requires every file whose class methods it names; `script/preview-e2e` checks the refusal |
| Rule 76: a constant resolves as in CRuby; an unresolved one warns at compile time and raises `NameError` when reached | Code outside `module Cybertrain` writes `Cybertrain::DB` (generator/association_emitter.rb; the `DB` aliases in test/) |
| Rule 105: Spinel refuses a call that is provably undefined at build time (docs/limitations.md) | spikes/phase5/durations_month.rb shows that `1.month` raises `NoMethodError` at run time once a class defines `month` |
| Rules 16, 38 and 99: `Class#name` and `case rec when Post`, a protected method called from a class method, `dup` of a user-defined object as a shallow copy | Ordinary Ruby, recorded so that nobody takes them for Spinel rules; the generated `Relation#dup` copies its Arrays (relation/typed.rb) |
| Rules 85, 87, 95, 102, 103, 106, 111, 113, 119, 121: forms that work | `Queue#pop(timeout:)` (cybertrain-hotwire's stream/hub.rb), class methods added to `Time` and `Date` (time_ext.rb, clock.rb), `binding.local_variable_get(:if)` (rate_limit.rb, generator/routes_dsl.rb), a thread-local locale (i18n.rb), the Time reader names on `ZonedTime`, the feature registry (feature.rb), `Cybertrain.error.handle` (error_reporter.rb), a frozen `NO_SCOPE` (logger.rb), a nullable String reader beside a framework method of the same name (ident.rb) |
| Rule 115 is a measurement and rule 118 is how a thread test is written | Logger holds its lock around the one write (logger.rb); test/error_reporter.rb pushes one release token per delivery |

#### 1.4 Other workarounds named in comments

Each is a comment in cybertrain/ or test/ that names a Spinel behaviour. The
workaround is in the code; the behaviour was not run on the pin.

| Comment | What was seen | What CyberTrain does, and where |
| --- | --- | --- |
| blob_store.rb and config/files.rb | `Dir.mkdir(dir, mode)` ignored the mode | `File.chmod` after `Dir.mkdir` for a directory made for secrets or blobs |
| template/interpreter.rb and form_builder.rb | An interpolation does not call a user-defined `to_s` | `to_s_value` and `FormBuilder.value_text` call `to_s` for objects |
| generator/routes_dsl.rb | A class with an instance method named `new` does not compile | The generated routes call `new_action`, which gen writes for a controller with `def new` (that shape compiles on the pin) |
| generator/inflector.rb | Regexp objects cannot be kept in a collection | Each inflection table is written out as literal regexes |
| template/helpers.rb (`Helpers#hidden_fields`) | A method that appends to a String it was given makes the GC write barrier run on the caller's stack slot, which later crashes a minor collection | Tag builders append what a helper returns and never pass their buffer down |
| websocket.rb | A method that returns a value-type object from inside a `synchronize` block does not compile with the whole framework in the program | Each status field is read under the lock by its own method, and `WebSocket.feed_status` builds the `Status` outside |
| test/cli_toolchain.rb | `File.join(Dir.pwd, *parts)` passed only the first element of the splat (2026.09.12) | The helper takes one joined argument |
| password.rb and cybertrain-hotwire's stream.rb | `Base64.urlsafe_decode64` is not relied on to take unpadded input | The text is padded back before decoding |

#### 1.5 Workaround removed

| Item | What the framework does now | The fix upstream |
| --- | --- | --- |
| H (rule 77) | `DB.with`'s block value is used directly (db/base.rb; test/db_with_value.rb); rule 77 is Closed | #10415 (test/block_forward_value_class.rb) |
| C | test/template_engine.rb builds the layout Hash and passes it through a local; test/client.rb and test/router.rb write the attribute-write shapes plainly | #10258, #10259, #10525 and #10524 |
| 2 | `Html.escape` takes `str = value.to_s` and has no `case value when String` (html.rb); rule 56 is Closed | Not found; the callers' `x.to_s` is kept for speed |
| X (rule 94) | `Runner.run` scans `app/controllers` once and hands the result to both emitters (generator/runner.rb); spikes/NOTES.md rule 94 says no workaround is kept | Not found; #11785 fixes a different shape |
| Rule 79 | test/console.rb writes `out << message_raised { raise "..." }` plainly; rule 79 is Closed | #11137 (test/yield_block_raises_str_store.rb) |
| Rule 75 | `Process.spawn` and `Process.wait` (main.rb, test/rate_limit_store.rb); rule 75 is Closed | 28ddc0a761 (test/kernel_spawn_bare.rb) |
| Rule 61 | No rescue in cybertrain/ names `JSON::NestingError`; rule 61 is Closed | a39414338a (test/json_error_hierarchy.rb) |
| Q (rule 86) | `inclusion:` / `exclusion:` and `where` take a Range of any ends (validator.rb, relation.rb); rule 86 is Closed | #10998 (test/time_range.rb) and #11639 (test/range_boxed_any_ends_is_range.rb) |
| AT (rule 112) | `BuildLock#same_file?` takes `f.stat` with no `IO.for_fd` (cli/build_lock.rb); rule 112 is Closed | #12626 (test/file_instance_stat_reads_descriptor.rb) |
| AY (rule 124) | `Console.unknown_model` and `unknown_record` end in their `raise` (console.rb); rule 124 is Closed | #12628 (test/yield_block_const_void_call_poly_slot.rb) |
| AV (rule 17), AW (rule 27) | CRuby-valid definition order and framing by byte, as advice; rules 17 and 27 are Closed | #12630 (test/class_read_before_header_raises.rb) and #12629 (test/socket_bytes_append_incompatible.rb) |
| AU | Nothing in cybertrain/ is written around `strip`; request text is validated with `Query.utf8!` before any `strip` | #12625 (test/strip_invalid_utf8_raises.rb) |
| BF (rule 128) | A generated STI subclass still defines `create`, `create!` and `from_row`, because Ruby's own lookup needs them there (generator/models_emitter.rb; design.md D222); rule 128 is Closed | #18206 (test/super_into_mixin_value_classes.rb) and #18614 (test/super_cmethod_calls_override.rb) |
| BG (rule 129) | `Notifications.instrument` writes the exception into its payload itself (notifications.rb); rule 129 is Closed | #18149 (test/empty_hash_default_any_key_group_converges.rb) |
| BJ (rule 130) | gen asks `File.file?` for the files of public/ (generator/public_emitter.rb); rule 130 is Closed | #18551 (test/file_p_special_file.rb) |
| BK (rule 131) | gen's byte literals give `gsub` a Hash (generator/public_emitter.rb); rule 131 is Closed | #18585 (test/gsub_hash_binary_bytes.rb) |
| BL (rule 132), in part | A static build no longer rewrites the text of a `warn` with `uplevel:` in the C (cli/static_build.rb); the load path and the computed requires are still rewritten | #18730 (mk/test.mk, `cli-opts-test`) |
| BN (rule 133) | `RequestList` inherits `<<` and `deconstruct` from Array (request_list.rb); rule 133 is Closed | #21764 and #21763 |
| BR (rule 137) | `TypedRelation#select` has no `return` that is never taken (relation/typed.rb); rule 137 is Closed | Not looked for |
| BT (rule 139) | `Relation` has no `add_records__calc` beside TypedRelation's (relation/grouped.rb); rule 139 is Closed | #21765 |
| BW (rule 145) | `FormObject` has no method with a `RecordInvalid.new` for the type (form_object.rb); rule 145 is Closed | #21762 |
| Rule 8, in part | `when Time` first only where the arm has a body of its own | Not found |
| 3, A, F, G, I | Never had a workaround; each is fixed in the pin: #10257 (3), #10254 (A), #10260 (F), #10262 (G), #10735 and #10786 (I) | Same |
| 4, 5 (b), N, BA, BB, rule 48 | Never had a workaround | #8702 and #10024 (4), #11646 (5 (b)), #11184 and #11219 (N), #12782 (BA), #12929 (BB), a39414338a (rule 48); N, BB and rule 48 pass (run); rule 80 keeps its offloaded SQLite calls under AB |
| BO, BQ, BV | Never had a workaround | Not looked for |
| BP, BS, BX, BY | What was written because of them stays for a reason of its own ("Item register"); rules 135, 138, 146 and 147 are Closed | #19805 (BP), #21761 (BS), #21766 (BY); BX not looked for |
| AK, AX, BE, BH, BI, AH, E, J, rule 114 | Never had a workaround; the framework's one-program-per-file suite is not one for AK; blocks that take their receiver (rule 2) are not one for BE | AK and E: not found; AX: the format of json 2.18.0, which CRuby 4.0 bundles; BE: #18203 (test/class_body_block_ivar_instance_exec.rb); BH: #17744 and #17749; BI: #18231 (test/hash_literal_undefined_constant_value.rb); rule 114: #18223 (test/sleep_zero_yields_turn.rb); AH: the json generator's own format (6975e5797a); J: not a Spinel behaviour (mixed AddressSanitizer build) |

### 2. What a change in Spinel would give CyberTrain in speed

Requests a second are examples/blog's on one CPU unless a row says
otherwise; each figure names the build it was measured on, and none was
re-measured on the pin.

| What Spinel does | What it costs CyberTrain, as measured | What CyberTrain does today | The change in Spinel | Where it stands |
| --- | --- | --- | --- | --- |
| 5 (a). The full-collection cadence falls to every collection for a server's request garbage | 83% of collections full; fixing the interval at 8 gives 16 to 17% more requests a second (2026.10.27.7020; the same rule and the same 83% on 2026.11.04.7026) | `SPINEL_GC_FULL_INTERVAL=8` in the Dockerfiles; bench/run leaves it unset | Weigh what a full mark costs against the promoted garbage it frees, or make aging work with the slab | Fixed, #12747 (test/gc_full_cadence_request_garbage.rb), in the pin; aging stays off while the slab is on (lib/sp_gc.c); not measured on the pin |
| AA. Closure cells are allocated on entry to the method that holds the block | 576 of an article page's 1,650 objects (35%), and `eval_expr`'s alone 756 of the list page's (41%); writing around three methods took the pages to 1,073 and 1,058 objects (2026.11.04.7026, 2026-11-05) | `while` loops on the request path; 85 methods of examples/blog's program allocate 176 cells on entry (generated C, 2026-11-13) | Allocate a cell where the block is made, so a call that never reaches the block pays nothing | #12745 (test/closure_cells_at_capture.rb), in the pin, makes the cells where a closure is built, except where a cell is used another way or a rescue's setjmp is present; not measured on the pin |
| AB. A foreign call holds its OS worker | At one worker a long SQLite call stalls every request for as long; a writer waiting in the busy handler stalled the server for 5 s (saeki-mototsune/CyberTrain#134) | SQLite calls that wait are `offload: true` (db/sqlite_ffi.rb) | `offload: true` is Spinel's answer to a `blocking: true` call holding its worker's green threads | Documented, docs/FFI.md; run: `blocking: true` and no option still hold the worker and `offload: true` does not; `Socket.getaddrinfo` runs on an offload thread (#12712, in the pin) and does not hold it |
| 5 (b). At one worker the sweep is handed to a thread that shares the CPU | 5.4% fewer requests a second, 12% higher p99 (2026.10.27.7020) | Nothing | Start no sweeper when the process may use one CPU | Fixed, #11646 (test/gc_one_cpu_sweeps_inline.rb), in the pin |
| L. `SPINEL_WORKERS=N` counts a main that only waits; a helper's spawns stay on that helper | A second worker gave 0 to 2% on the pages without the workaround, 24 to 44% with it; connections split 15 to 3 between two helpers, which is queueing latency | `workers + 1` | Place a thread a helper spawns as main's spawns are placed | Documented, docs/thread.md (da4485a580); the placement half is not traced to a commit |
| A block allocates a Proc and its cells per call; `each { return }` is a `setjmp` and a Proc | The template interpreter's loops, `run_before_callbacks` and the partial lookup were `while` loops on 2026.09.12 | `while` on the request path | Inline the blocks of known iterators; a non-local return without `setjmp` when the block is inlined | Not re-checked on the pin |
| An FFI `:str` return always copies, and a `:str` argument is copied on the way in | 44 allocations an article page for 22 text values, 120 on the list page (2026.11.04.7026); a BLOB is copied twice on the way in (rule 60) | DATETIME columns are read as epoch seconds in C; nothing for text | A borrowed or into-buffer return | Not re-checked on the pin; under "FFI and tools" |
| `"#{v}"` allocates and copies when `v` is a String | An object per interpolation | `v.to_s` where the value is a String (rule 56) | Skip the copy where the result is never mutated | Not re-checked on the pin |
| `str << int` builds a one-character String | An object per byte appended | `setbyte` into a sized String, or literals | Append the byte directly | Fixed in the pin for a codepoint below 0x80 (#9342 and 9a79bfef1e, read); a codepoint of 0x80 or more still allocates ("Typing and code generation") |
| Boxing: `Array#clear` anywhere makes that Array polymorphic; an Array of the class that holds it; a Hash with object values; a nullable object parameter; a narrowed value returned (rule 71) | Every access on them is a dynamic dispatch | `Engine` keeps Templates in an Array found through a String => index Hash and assigns a fresh Array instead of `clear`; `INode` slots never nil; `Cast.hash` / `Cast.array` | Keep the element type through `clear`; a nullable object type | Not re-checked on the pin |
| AC. `URI.decode_www_form_component` is quadratic on non-ASCII text | 117, 463 and 1,883 ms for 50,000, 100,000 and 200,000 bytes after one e-acute (2026.11.04.7026, 2026-11-13); CRuby 1 ms each | spinel-http's `Query.decode` | A linear decode | Fixed, #11786 (test/uri_decode_non_ascii.rb), in the pin; the test holds the result, not the linear time |
| `URI.encode_www_form_component` runs a regular expression per character | About 11% of the CPU of a page that writes the session cookie (2026.11.04.7026, a macOS profile, 2026-11-05) | `Cookies.serialize` skips it for a value of unreserved bytes (`Query.plain?`): 15.6 to 2.1 µs for 205 bytes | A byte loop | Not reported |
| `Digest::SHA256#update` keeps the bytes and hashes them at the end; there is no HMAC over a streaming state | 12 objects a request in `Session.load` and `Crypto.hmac_digest`; PBKDF2 is two digests and two concatenations per iteration, 1.09 s for 600,000 (compiled, 2026-10-22) | HMAC and PBKDF2 in Ruby over the one-shot digest | Expose the runtime's SHA-256 state | Not asked |
| 6. The system allocator | jemalloc gave 1.3 to 1.4 times the requests on 2026.09.12; on 2026.11.04.7026 -3 to +1% on the pages and +18% on the POST | `allocator = "jemalloc"` as a commented-out line in the spin.toml `cybertrain new` writes | A size-class pool for the runtime's small objects | Documented, docs/spin.md: the system allocator is the default and jemalloc is offered through the manifest's `allocator` field; the runtime's own slab allocator for objects and Strings is on by default (docs/thread.md); not measured on the pin |
| 7. An uncontended `Mutex` between two workers can wait for seconds | The two-core benchmark failed one run in two (2026.09.12) | No lock on the request path, which costs the framework its process-wide caches and development its parallelism (rule 57) | Find the cause | Not found; not reduced and not retried on the pin |
| E. `each_key` on a polymorphic Hash allocates boxed Arrays; `sp_StrPolyHash_set` allocates Strings | 852 objects a page against 511 for one source (2026.10.09-7009) | Nothing | Iterate without the Arrays | Not found; not measured on the pin |
| Allocations nobody has attributed: `sp_PolyArray_new` and `sp_String_new_inline_len` | 187 and 119 objects an article page (2026.11.04.7026) | Nothing | `SPINEL_ALLOC_SITES` naming the Ruby method, not the runtime function | A tool, under "FFI and tools" |
| The monitor's timer turns take the scheduler lock | 0.32 `futex` a request, about 215 turns a second under load (2026.10.27.7020) | Nothing | None asked | Fixed, #8702 and #10024, in the pin; no upstream test counts futex calls |
| A `case` over String literals tries its arms in order | 293 ns a lookup over 200 arms; CRuby hashes them, 183 ns (2026.11.04.7026, 2026-11-10) | The generated asset table is such a `case` (generator/assets_emitter.rb) | Hash or switch on literal Strings | Small; not asked |
| Whole-program analysis on every build | A development rebuild of examples/blog was 8 s, 3.9 of it Spinel's analysis (2026-11-05); writing the blog's C took 52 and 57 s cold on a 4-vCPU cloud VM (`spinel bin/blog.rb $(spin flags) -c`, 2026-11-13); `spin test` was 9 of CI's 21 minutes on Ubuntu when D34 measured it | `--incremental`, a freshness check before `spin run gen`, CI in four shards (D12, D34) | A faster analysis; freshness by dependency in spin | A developer's time, not a request's; not asked |
| 4. Parking a fiber went through the monitor thread; `String#to_sym` searched linearly | About a fifth of a request on 2026.09.12 | Nothing | The monitor half is cut by #8702 and #10024 | Both fixed in the pin (read): the monitor half by #8702 and #10024, and `sp_sym_intern_n` looks a name up in a hash table (src/codegen.c, "Typing and code generation") |

### 3. Every known Spinel bug, by where it stands

"Bug" here is a behaviour that differs from CRuby or stops a build, and is
not by design. Costs are in 2; what is by design is in 1.3.

The groups are the states of "Item register". A row that begins "Run:" says
what the item's program did in the run of 2026-12-22; the rest of a row is
the reading of the pin and of matz/spinel a67486ba6e. "In the pin" means
the commit is an ancestor of 2026.12.21.20494. The items under "Closed" are
closed as "Item register" defines it; a pass does not close an item.

**Open: the pin still has them.**

| Item | Status |
| --- | --- |
| AX | Not a Spinel behaviour: json 2.18.0, which CRuby 4.0 bundles, answers as Spinel does (the program differs from CRuby 3.3.6's json 2.7.2). A candidate for withdrawal. |
| BL | Half fixed: `--file-prefix-map` leaves the build machine's directory in the load path and in the two tables of a computed require, by which the program looks files up at run time. `cybertrain build --static` rewrites them in the C (cybertrain/cli/static_build.rb, rule 132). |

**Passes (run), workaround still in place.**

| Item | Status |
| --- | --- |
| AL | Run: `spin build` leaves build/bin/gen alone after a change to a file it does not load. matz/spinel#18235 (tools/spin_e2e.sh, `testedit`). `ToolBinary.fresh?` still decides (rule 108): it also chooses between gen compiled and gen interpreted. |
| BD | Run: rechecks/2026.12.14.16721/bd_offload_idle_count.rb prints `bad=0`. #17177. The busy handler still gives its pool thread back every millisecond, for the pool's cap and the log of a long wait (cybertrain/db/sqlite_ffi.rb, design.md D175). |
| K | Run: CRuby's result from rechecks/2026.11.15.7033/r78_puts_nil_io.rb and rechecks/nil_only_puts_openssl.rb. #11129 (8ec94a54ee, test/poly_io_puts_print_string_local.rb). `Logger#write_now` still writes with `@io.write` (rule 78). |
| O | Run: `connect_timeout:` raises IO::TimeoutError when the time is up. #11183 (acd880f6d2, test/tcp_socket_connect_timeout_unanswered.rb). cybertrain/net/socket.rb keeps its `connect_nonblock` connect for the request's deadline (rule 72). |
| P | Run: a silent TLS peer ends in the timeout set, and other threads run meanwhile at `SPINEL_WORKERS=1`. #11095 (dcc46945c2, packages/net/test/net_https_open_timeout.rb). `HttpClient` still does its own handshake and reads, for its deadline and its address policy. |
| Q | Run: CRuby's result from the rule 86 programs of rechecks/2026.11.15.7033/, rechecks/float_range_boxed.rb and container_shapes.rb. #10998 (Time and Date ends, test/time_range.rb) and #11639 (boxed Float Range, test/range_boxed_any_ends_is_range.rb). The validator options and `where` take a Range of any ends; rule 86 is Closed. |
| R | Run: CRuby's result from rechecks/2026.11.15.7033/r81_rescue_relative.rb, r89_rescue_gone.rb and r89_rescue_missing.rb, for rules 81 and 89 (rule 70's alias passes too, run on 2026-12-23). Rule 89's shape: #11650 (test/rescue_path_undefined_constant_raises.rb, with #11689 and #11690). No upstream commit or test was found for rule 81's same-name module shape or rule 70's module alias. The framework still spells rescued classes from the top and generates rescue arms only for defined classes. |
| S | Run: CRuby's result from rechecks/2026.11.15.7033/r90_yield_arg.rb. #11643 (test/yield_argument_runs_block_once.rb). cybertrain/cache.rb's fetch family still assigns `computed = yield` before the cast (rule 90). |
| T | Run: CRuby's result from rechecks/2026.11.15.7033/r91_exit_thread.rb. #10978 (2bad8cbc76, test/thread_exit_raises_in_main.rb). The feed supervisor still signals through `Background.feeds_failed?` (rule 91). |
| U | Run: CRuby's result from rechecks/2026.11.15.7033/r93_def_in_block.rb. #11683 (test/def_in_block_never_run.rb). cybertrain/generator/concerns_emitter.rb still writes a concern's `class_methods` as `def self.x` plus a forwarder from a copy whose block is blank (rule 93). |
| Y | Run: CRuby's result from rechecks/2026.11.15.7033/r82_module_ivar_lambda.rb. #11800 (test/class_body_ivar_lambda_param.rb, Y's program). The framework still makes its stored lambdas in methods (rule 82). |
| Z | Run: CRuby's result from rechecks/2026.11.15.7033/r88_stored_block_override.rb. No commit with Z's program as its test. Block-only methods stay off the base classes (rule 88, narrowed by rule 111). |
| AC | Run: CRuby's result from rechecks/2026.11.15.7033/r49_decode.rb, in 1, 2 and 4 ms. #11786 (173c9378f0, test/uri_decode_non_ascii.rb, which holds the result and not the linear time). spinel-http's `Query.decode` still copies byte chunks (rule 49). |
| AD | Run: CRuby's result from rechecks/2026.11.15.7033/r52_byteindex.rb, rechecks/differing/invalid_utf8.rb and invalid_utf8_shapes.rb. #11787 (84aa303b1a, test/string_byteindex_char_boundary.rb, the item's own line). spinel-http still validates request text up front with `Query.utf8!` (rule 52). |
| AE | Run: CRuby's result from rechecks/2026.11.15.7033/r54_superclass.rb, rechecks/exception_shapes.rb and rescue_shapes.rb. No commit or test makes `superclass` answer for a package's exception class. `ClientError::CLIENT_FAULTS` and script/check-client-faults stay (rules 47, 53, 54). |
| AF | Run: CRuby's result from rechecks/2026.11.15.7033/r100_float_round.rb. #11770 (8cceb08f6e, test/float_round_n_boxed_tie.rb). `Cast.round_digits` still rounds on the digits of `Float#to_s` (rule 100). |
| AG | Run: its program prints `Errno::EADDRINUSE` (a privileged port was not tried). 69fb73d001, a direct master commit with no pull request of its own (test/tcp_server_port_in_use.rb); first tag 2026.11.14.7031. spinel-http's `bind_listener` with `privileged_denied?` is still in place; the privileged-port case has no upstream test. |
| AI | Run: spikes/phase4b/locale_hash.rb compiles in 3.1 s and locale_hash_split.rb in 6.6 s, so the split costs time there; not measured in an application. #14760 builds a large typed literal from static tables when its String leaves are frozen literals (src/codegen_expr.c, src/repr.c). The framework keeps writing locale tables as fill methods (rule 101). |
| AJ | Run: CRuby's result from the rule 104 programs of rechecks/2026.11.15.7033/ and rechecks/builtin_superclass_*.rb. #11443 (7d36f11960, test/class_of_builtin_value_ancestry.rb). cybertrain/exception_lineage.rb still keeps `BUILTIN_PARENTS` (rule 104). |
| AN | Run: CRuby's result from spikes/phase5/nil_default_time.rb. #11447 (5e4acba267, test/nil_default_time_param.rb). The `NO_EXPIRES` default in spinel-http and the `Cast.time_or_nil` calls in cybertrain/cookie_jar.rb stay (rule 109). |
| AO | Run: CRuby's result from spikes/phase5/case_nullable_temp.rb. #12334 (5f9e81dfc, test/case_nilable_subject_next_method.rb). Rule 110's `if` chains stay in the framework. |
| AP | Run: CRuby's result from spikes/phase5/queue_in_array.rb. #11747 tests only a mixed Array's element; no upstream test holds an Array of only Queues. test/logger_scope.rb keeps its workaround (rule 117). |
| AQ | Run: CRuby's result from spikes/phase5/stringio_threads.rb, six runs of six. #12783 (a4a7c6c52, packages/stringio/test/stringio_threads_write.rb). `Logger::LOCK` stays (rule 116). |
| AR | Run: CRuby's result from rechecks/differing/require_in_regex.rb. The pin takes requires from the parse tree's call nodes only (`sp_load_call`, src/spinel_parse.c). No upstream test holds a require inside a regex literal. test/gen_jobs.rb's split keyword stays (rule 122). |
| AZ | Run: its programs stay near 4 MB of peak RSS, the `clone` shape included. Symbol#to_s by #12115, `.freeze` by #12166, `String#clone` of a frozen String by #12784 (test/string_clone_frozen_collected.rb, the only one with a test). `Cybertrain::Key.string_of` is still in place (rule 125). |
| rule 3 | Run: CRuby's result from rechecks/dispatch_shapes.rb. 1ba7c1432b (issue #4514, test/subclass_only_method_with_args.rb). The base stubs stay (cybertrain/model.rb `def read_attribute(name) = nil`). |
| rule 4 | Run: CRuby's result from rechecks/dispatch_shapes.rb. The framework keeps String-keyed class registries (cybertrain/model.rb). |
| rule 5 | Run: CRuby's result from rechecks/dispatch_shapes.rb. Upstream documents no such limitation. The subclass wrappers of cybertrain/relation/typed.rb stay. |
| rule 6 | Run: CRuby's result from rechecks/dispatch_shapes.rb. The framework stores lambdas and makes no Method objects. |
| rule 7 | Run: CRuby's result from rechecks/type_shapes.rb. The generated models still assign Times through `Cast.time_or_nil`. |
| rule 8 | Run: CRuby's result from rechecks/type_shapes.rb. The `when Time` arms that come first stay where they have a body of their own (cybertrain/dev/error_page.rb, cybertrain/console/printer.rb). |
| rule 9 | Run: CRuby's result from rechecks/type_shapes.rb. No commit with rule 9's shape. The seeded-and-emptied containers that cite it are still throughout cybertrain/. |
| rule 10 | Run: CRuby's result from rechecks/type_shapes.rb. The distinct framework-internal names that cite it are still in cybertrain/. |
| rule 12 | Run: CRuby's result from rechecks/value_shapes.rb. The tests of `k, v = s.split("=", 2)` (test/issue_3164.rb, test/issue_2927.rb) predate the build rule 12 was seen on. The indexing stays (cybertrain/db/sqlite/cli.rb). |
| rule 14 | Run: CRuby's result from rechecks/type_shapes.rb. The element-by-element comparison stays (cybertrain/template/interpreter.rb). |
| rule 18 | Run: CRuby's result from rechecks/value_shapes.rb. 7349e06dff (#6048, test/cvar_reopen_body.rb). The framework still keeps module-level ivars in place of `@@` variables (db/base.rb, config.rb, logger.rb). |
| rule 19 | Run: CRuby's result from rechecks/io_shapes.rb. bdd828902a (issue #6158, test/io_poly_print_puts.rb: `puts` on an ivar holding `$stdout` or a StringIO). `Logger` still keeps `@io` StringIO-or-nil and writes to STDOUT on a separate branch. |
| rule 20 | Run: CRuby's result from rechecks/socket_bare_readpartial.rb. 1e0dba06f4 (issue #4528, test/socket_readpartial_idle_thread_gc.rb). `wait_readable` still comes before each `readpartial`, because its nil return is the idle timeout. |
| rule 21 | Run: CRuby's result from rechecks/socket_shapes.rb. No test of a socket passed as a `Thread.new` argument and then waited on. Sockets still reach threads through method parameters. |
| rule 26 | Run: CRuby's result from rechecks/type_shapes.rb. #7251 (a31952810a, test/attr_op_write_value.rb). Kept only as a writing rule that names no code. |
| rule 28 | Run: CRuby's result from rechecks/io_shapes.rb. #5502 (a54fd58bb4, test/uri_decode_bad_escape.rb). The framework still refuses malformed escapes itself through spinel-http's `Query.decode_valid`. |
| rule 29 | Run: CRuby's result from rechecks/type_shapes.rb. `each_key` (cybertrain/html.rb) and `name_in?` (cybertrain-hotwire's cybertrain/stream.rb) stay. |
| rule 30 | Run: CRuby's result from rechecks/dispatch_shapes.rb. `Controller::DEFAULT_STATUS` stays. |
| rule 31 | Run: CRuby's result from rechecks/dispatch_shapes.rb. The framework calls `block.call(self)` in place of `yield self` (cybertrain/controller.rb). |
| rule 32 | Run: CRuby's result from rechecks/rescue_shapes.rb. Rescues stay in plain methods that take the block as a Proc. |
| rule 34 | Run: CRuby's result from rechecks/type_shapes.rb. The framework still gives each method name one return type. |
| rule 35 | Run: CRuby's result from rechecks/type_shapes.rb. The mutation stays in `Session#csrf_token!` and the flash payload methods. |
| rule 39 | Run: CRuby's result from rechecks/type_shapes.rb. `SafeString#+` builds its result in two steps (cybertrain/html.rb). |
| rule 40 | Run: CRuby's result from rechecks/dispatch_shapes.rb. cef493e200 (#4529, test/poly_call_user_call_arity_shadow.rb). Entry points are still named `helper_call` and `feature_middleware`. |
| rule 41 | Run: CRuby's result from rechecks/type_shapes.rb. The whole-framework test programs and the check in script/check-reserved-names stay. |
| rule 42 | Run: CRuby's result from rechecks/dispatch_shapes.rb. 1bb3b777b5 (#5197, test/proc_param_default_and_kwarg_escape.rb) and bf46f83b7e (#6104, test/proc_literal_through_poly_slot.rb). Lambdas are still handed over positionally or through a method (`Gen::Routes.url_resolver`). |
| rule 43 | Run: CRuby's result from rechecks/type_shapes.rb. 8ec905291d predates the observation. Generated models keep `attr_writer`, but for normalized, date and datetime columns, whose writers are `def`s. |
| rule 44 | Run: CRuby's result from rechecks/rescue_shapes.rb. `DB.transaction` blocks avoid `break` and `return` (cybertrain/db/pool.rb, cybertrain/db/sqlite/connection.rb). |
| rule 45 | Run: CRuby's result from rechecks/rescue_shapes.rb. Transaction rescues are still kept out of nested blocks. |
| rule 46 | Run: CRuby's result from rechecks/exception_shapes.rb and type_shapes.rb, and endless recursion raises SystemStackError on the main thread and on another. No fix for the namespace or Hash-literal parts. Small thread stacks are documented in Spinel's docs/thread.md (256 KB by default, `SPINEL_FIBER_STACK`). `MAX_RENDER_DEPTH = 12` and the Hash seeds stay. |
| rule 50 | Run: CRuby's result from rechecks/rescue_shapes.rb. fb8ba1cc5a (issue #6552, test/setjmp_local_volatile.rb). Yielding transaction methods still use a `rescue` and no `ensure` (cybertrain/db/sqlite/connection.rb, cybertrain/db/pool.rb). |
| rule 51 | Run: CRuby's result from rechecks/container_shapes.rb. Never reduced from test/router.rb. One key type, Symbols, per program stays. |
| rule 55 | Run: CRuby's result from rechecks/container_shapes.rb. e19bcf258b covers only Array elements reached through a parameter or a block. test/router.rb does not assert an append through a Params reader. |
| rule 60 | Run: CRuby's result from rechecks/value_shapes.rb. No commit or test for the `strlen` copy into a loop's append buffer; the interpolation half is fixed by 8dfe4be8ce (#4634, test/format_interp_binary.rb). Such locals still start as `+""`. |
| rule 62 | Run: CRuby's result from rechecks/openssl_dispatch.rb. 7cdf4824d2 (issue #4816, test/poly_string_builtin_under_user_name.rb). The fresh `to_s` locals stay (cybertrain/router.rb, cybertrain/mailer.rb). |
| rule 63 | Run: CRuby's result from a small program of the rule's shape. No commit or test has the shape; #12430's per-scope slots are the nearest change. Test programs still name each block's locals apart. |
| rule 66 | Run: CRuby's result from a small program of the rule's shape. The buffer-append half by #8259 (9d1db5c45b, test/strbuf_accumulator_lent.rb). No fix was found for the `def name` half, and `TimeZone#zone_name` stays. |
| rule 67 | Run: CRuby's result from a small program of the rule's shape. 65e078b748 was already in 2026.09.12 where this failed. Pooled connections are still called with the plain transaction methods. |
| rule 68 | Run: CRuby's result from a small program of the rule's shape. `DB.with` stays yielding, and loops are hoisted into methods. |
| rule 69 | Run: CRuby's result from rechecks/block_call_shapes.rb. The one-level form stays (`DB.run_transaction`, `Controller#run_action`). |
| rule 72 | Run: CRuby's result from rechecks/outbound_socket_shapes.rb. Socket#bind and #connect with a sockaddr (#9762), IPSocket.getaddress (#9456), Socket::ResolutionError (#9539) and `connect_timeout:` (#11183). cybertrain/net/socket.rb keeps its destructuring and `SO_ERROR` forms. |
| rule 73 | Run: CRuby's result from a small program of the rule's shape. `Config#initialize` still assigns every ivar itself. |
| rule 74 | Run: CRuby's result from a small program of the rule's shape. 7dd772b721 (#6970, test/const_lookup_ancestors_on_collision.rb). The test receivers still write `Receiver::MAX_LINE_BYTES`. |

**Passes (run), no workaround in the framework.**

| Item | Status |
| --- | --- |
| N | Run: CRuby's result from its program. #11184 and #11219 (test/hash_return_follows_late_widened_ivar.rb, test/late_hash_widen_holders.rb). No workaround. |
| AS | Run: rechecks/differing/env_nonliteral_key.rb, built with the framework, prints `set: 0.0.0.0`. d509dadcc2 (#12115) removes the side channel the item's generated C showed, but no test covers the shape. Nothing in the framework works around it. |
| BB | Run: rechecks/2026.11.15.7033/bb_offload_stale_byte.rb leaves no pipe holding a byte through 1,000,000 instant calls. #12929 (6d13736c1, test/ffi_offload_wake_byte.rb). Nothing in the framework is written around it; the offloaded SQLite waits of rule 80 have the fix under them, as rule 80 says. |
| rule 48 | Run: CRuby's result from rechecks/json_error_shapes.rb, and rechecks/differing/rescue_from_json_error.rb built with the framework. a39414338a makes `JSON::ParserError` a known exception class, and test/json_error_hierarchy.rb uses it as a value. The `rescue klass` and class-body `rescue_from` shapes are held by spikes/rechecks/json_error_shapes.rb. Nothing in the framework works around it. |

**Fixed upstream, in the pin, workaround still in place; not run.**

| Item | Status |
| --- | --- |
| 5 (a) | #12747 (test/gc_full_cadence_request_garbage.rb) addresses the collapse to every collection full. The Dockerfile `cybertrain new` writes and examples/blog/Dockerfile still set `SPINEL_GC_FULL_INTERVAL=8`, and no run on the pin has measured whether it is still needed. |
| M | #11193 (820b9a6a6e, packages/pty/test/pty_stdout_written_through.rb). `Console.run` still flushes after its banner and every prompt (rule 83). |
| W | #11801 (test/proc_reader_reach_skips_unrelated_appender.rb, W's call shape) and #11860. W itself was never reduced and the blog was not rebuilt without the copy, so `Component` still passes `"#{@name}"` (rule 97). |
| AA | #12745 (test/closure_cells_at_capture.rb) makes a method's closure cells where the closure is built, except when a cell is used another way or a rescue's setjmp is present. The framework's `while` loops remain, and its cell counts were not measured on the pin. |
| rule 64 | da29fd2ccf (issue #4864, test/cvar_gc_root.rb). Objects are still kept out of `@@` variables. |

**Fixed upstream, in the pin, no workaround in the framework; not run.**

| Item | Status |
| --- | --- |
| 5 (b) | #11646 (test/gc_one_cpu_sweeps_inline.rb), stricter by #11697. `SPINEL_GC_CONC=0` was never set. |
| BA | #12782 (test/thread_spawn_birth_file_not_rooted.rb): `sp_Thread_spawn_fiber_at` in lib/sp_sched.c no longer roots the file name. No workaround. |

**Closed** ("Item register" has each row).

| Item | Status |
| --- | --- |
| 2 | No Spinel commit was found that fixes the narrowing. `Html.escape` takes `str = value.to_s` with no `case value when String`; rule 56 is Closed. |
| 3 | #10257 (test/array_conditional_alias_widening.rb, the item's program) and #10417 for 17 or more arms. |
| 4 | #8702 and #10024. |
| A | #10254 (test/instance_eval_bare_call_block_params.rb). |
| C | #10258, #10259 and, for the refusal, #10525 and #10524. |
| F | #10260 (test/nil_call_argument_keeps_side_effects.rb). Nothing cites rule 126, though its last line is not set to "Closed". |
| G | #10262 (test/str_append_binary_encoding.rb). |
| H | #10415 (test/block_forward_value_class.rb); rule 77 is Closed. |
| I | #10735 and #10786 (test/object_array_constant_array_new.rb, test/object_array_constant_path_array_new.rb). |
| J | Not a Spinel behaviour: lib/sp_fiber_ctx.h requires the runtime and the program both to be built with AddressSanitizer, and the report came from a mixed build. The frozen-String report found with it is fixed by #11138 (a794e3f2cf, in the pin). |
| AT | #12626 (test/file_instance_stat_reads_descriptor.rb); rule 112 is Closed. |
| AU | #12625 (test/strip_invalid_utf8_raises.rb). |
| AV | #12630 (test/class_read_before_header_raises.rb); rule 17 is Closed under AV. |
| AW | #12629 (test/socket_bytes_append_incompatible.rb); rule 27 is Closed under AW. |
| AY | #12628 (test/yield_block_const_void_call_poly_slot.rb); rule 124 is Closed. |
| rule 33 | a39414338a (refs #7797, test/json_error_hierarchy.rb). NOTES marks the rule Closed, yet cybertrain/http/json_body.rb writes `rescue JSON::ParserError, StandardError`. Run: `rescue StandardError` around `JSON.parse("{")` in a controller built with the framework rescues the error. |
| rule 61 | a39414338a gives `JSON::NestingError` its CRuby parents. No rescue under cybertrain/ names it. |
| rule 75 | 28ddc0a761 (test/kernel_spawn_bare.rb). `Process.spawn` and `Process.wait` are called in cybertrain/main.rb. |
| rule 79 | #11137 (test/yield_block_raises_str_store.rb, the rule's program) with #11143 to #11145. |

**Unknown upstream: no commit or test with the item's shape was found, and
no run shows the item gone.**

| Item | Status |
| --- | --- |
| 1 | No Spinel commit names the generated-new shape. Rule 65's argument-list shape is held by #8842 (test/path_call_args_rooted.rb). `SafeString.of` and the locals of rules 58 and 65 stay, marked Permanent. |
| 7 | Not reduced and not retried on the pin. Locks stay off the request path under rule 57. |
| E | A measurement with no reduced program; not measured on the pin. Nothing in the framework is written around it. |
| V | Not reduced. #11784 (test/poly_builtin_arm_string_arg_not_answer.rb) fixes the `fmt(time, pattern)` shape and is in the pin; whether it covers V was not checked. `Strftime.walk` stays (rule 96). |
| X | #11785 fixes a different non-converging shape. `Runner.run` hands one scan of app/controllers to both emitters, so the workaround is gone, as rule 94 says. |
| AK | Neither a fix nor a documented limit was found. The item rests on the 2026.11.04.7026 measurement with spikes/phase5/bundle_suite.sh. |
| BC | Fixed upstream after 2026.12.07.16714 (run on master, 2026-12-23). test/polymorphic.rb leaves the generator check to test/polymorphic_gen.rb (rule 127). |
| rule 11 | The generated C was not looked at on the pin. The typed sentinels stay (cybertrain/cast.rb, relation.rb). |
| rule 36 | Passes (run, 2026-12-23). The test programs that require the framework still exercise every middleware they require. |
| rule 37 | A cost rule; the generated C was not read on the pin. `Controller.status_code` keeps a typed local. |
| rule 71 | `Cast.hash` and `Cast.array` still copy into seeded containers. |
| rule 92 | Run: rechecks/2026.11.15.7033/r92_concern_keeps_block.rb, which keeps its `included` block, is refused, and r92_concern_refusal.rb, which drops it, builds. The refusal of a call that cannot exist is documented (docs/limitations.md), and #11683 leaves out a block handed to a method that never uses its block, but its test checks defs, not the rule's refused call, and nothing upstream speaks to a kept block. The no-op stubs and blanked concern copies stay. |

**By design or documented upstream.**

| Item | Status |
| --- | --- |
| 6 | docs/spin.md keeps the system allocator as the default and offers jemalloc through the manifest's `allocator` field (fd2e348c33); Spinel's slab allocator is on by default (d43371a801). Not measured on the pin. CyberTrain's generated spin.toml offers jemalloc as a commented-out line. |
| B | Spinel declares `ffi_func` functions under private asm-labelled names and makes an undeclared call a build error (#10255, test/reject/ffi_source_undeclared_call.rb), as docs/FFI.md documents. cybertrain/db/sqlite_ffi.rb declares what it calls (rule 59). |
| D | Run: rechecks/2026.11.15.7033/r25_to_i.rb raises RangeError. 412a2200c8 makes `String#to_i` raise RangeError past 2**63-1; docs/int-overflow.md and docs/limitations.md document it. CyberTrain length-checks digits before `to_i` (rule 25). |
| L | docs/thread.md (da4485a580): a main that only joins counts among `SPINEL_WORKERS`, so such a program is given N+1, which `Application.spinel_workers` does (rule 22). |
| AB | docs/FFI.md: a `blocking: true` call holds its worker's green threads, and `offload: true` is the way out, which the waiting SQLite calls use (rule 80). Run: rechecks/2026.11.15.7033/r80_ffi_blocking.rb and r80_ffi_none.rb print `ticks=1` at `SPINEL_WORKERS=1` and r80_ffi_offload.rb `ticks=10`; `Socket.getaddrinfo` runs on an offload thread in the pin (#12712) and does not hold the worker; a SQLite read whose later rows are slow holds it, since those steps are plain calls. |
| AM | docs/limitations.md: a release build answers only the raise point's frame (0bfa57e3a2) and `--debug` gives the full backtrace. Run: the frame that raised is kept, and a builtin's own error (`nil.foo`, `Array#fetch`, `Integer()`) has none (design.md D163). CyberTrain still names a failing test by its `test` line (rule 107). |
| rule 1 | docs/limitations.md: a computed `send` reaches only names the program spells. Run: a computed `send`, `respond_to?`, `instance_variable_get`, `const_get` and `method_missing` match CRuby in small programs; `define_method` with a computed name in an instance method is refused. Permanent; cybertrain/ calls none of those methods with a computed name. |
| rule 2 | Run: rechecks/2026.11.15.7033/r02_instance_exec_stored.rb compiles and prints `7`, but an instance variable in a stored block reads nil (BE). docs/limitations.md documents NotImplementedError for a `self` read nested in a block an `instance_exec` runs that the compiler cannot trace. The framework hands the receiver to stored blocks as an argument. |
| rule 13 | docs/limitations.md: String literals are frozen with no opt-out. Buffers are built with `+""`. |
| rule 15 | docs/FFI.md: `ffi_buffer` is one static buffer for the whole program, so threads sharing it race. The framework mallocs an out-parameter per call (db/sqlite_ffi.rb, storage/vips.rb). |
| rule 23 | `spin test --regen` writes snapshots from CRuby (tools/spin.rb, docs/spin.md), so FFI tests take theirs through script/regen-snapshot. |
| rule 24 | docs/limitations.md: a call to a method the program never defines is refused at compile time. Tests require cybertrain/test themselves. |
| rule 84 | A class-method call that no class defines is refused as CR_NOMETHOD (src/codegen_util.c, test/collect/refusals.expected). script/preview-e2e checks for that refusal. |
| rule 98 | spin refuses to compile a C file that Spinel wrote inside a package tree (tools/spin.rb, aad659e64e, #4362). Probe output is written outside the package. |
| rule 105 | docs/limitations.md documents the build-time refusal of a provably undefined call (20a06d01c9). That `1.month` instead compiles to a run-time NoMethodError once some class defines `month` rests on spikes/phase5/durations_month.rb and spikes/phase5/durations_month.rb, neither re-run on the pin. |
| rule 120 | `spin test` reuses a test binary newer than every input (tools/spin.rb, #3202; docs/internals/spin.md section 5). |

**Not a Spinel behaviour, or a record of a form that works.** Nothing is
asked of Spinel.

| Item | Status |
| --- | --- |
| AH | Spinel writes these Floats as the json generator does, on purpose (6975e5797a, packages/json/test/json_float_format.rb). |
| rule 16 | Forms that work as in ordinary Ruby. |
| rule 38 | Ordinary Ruby visibility that CRuby also rejects; `assign_exec` stays public. |
| rule 76 | Spinel only warns at compile time about a constant it cannot resolve and raises NameError when the code runs, as CRuby does. Code outside module Cybertrain writes `Cybertrain::DB`. |
| rule 85 | `Queue#pop(timeout:)` works, and Spinel's own tests exercise it. |
| rule 87 | Class methods added to Time and Date from Ruby source work (cybertrain/time_ext.rb, cybertrain/clock.rb). |
| rule 95 | `binding.local_variable_get` with a literal name such as `:if` is supported (docs/limitations.md, test/binding_lvget.rb). |
| rule 99 | A shallow `dup` is ordinary Ruby; `Relation#dup` is CyberTrain's own. |
| rule 102 | `I18n` keeps the locale as a thread-local Symbol; spikes/phase4b/thread_locale.rb was not re-run on the pin. |
| rule 103 | Stored resolver lambdas and `with_locale` restoring in `ensure` work; spikes/phase4b/dictionary_lambda.rb was not re-run on the pin. |
| rule 106 | The Time reader names on `ZonedTime` are safe (spikes/phase5/durations.rb). |
| rule 111 | The feature registry shape of spikes/phase6/feature_registry.rb works; rule88_order.rb narrows item Z. |
| rule 113 | `Cybertrain.error.handle` is the one-rescue yielder the rule describes. |
| rule 115 | A measurement: the lock held for one write cost nothing measurable (spikes/phase5/logger_lock/run.sh). |
| rule 118 | How a thread test is written (test/error_reporter.rb). |
| rule 119 | Writes to a frozen `NO_SCOPE` raise FrozenError (test/logger_scope.rb). |
| rule 121 | A nullable String reader beside a String framework method of the same name compiles (test/framework_names_compiles.rb). |

## What is asked of Spinel now

Read on 2026-12-22 against the pin 2026.12.21.20494 and matz/spinel
a67486ba6e (2026-12-22 12:35 +0900): each commit named is in the
checkout, its test where it has one, and its place in the pin was checked
with `git merge-base --is-ancestor`. Where an item's program was run on
2026-12-22 (the top of this document), the row says what it printed, and
"passes (run)" means it printed CRuby's result. Neither a fix upstream nor
a pass closes anything by itself: an item fixed upstream whose
workaround is still in CyberTrain is "fixed upstream, workaround still in
place" until the pull request that removes it.

### 1. Fixed upstream or passing, workaround still in place

Each pull request or commit is in the pin. The third column is what
CyberTrain still does. M, W, AA and 5 (a) were not run.

| Item | Upstream (test) | In CyberTrain |
| --- | --- | --- |
| 5 (a). At one worker most collections are full | #12747 (test/gc_full_cadence_request_garbage.rb) | the Dockerfile `cybertrain new` writes and examples/blog/Dockerfile set `SPINEL_GC_FULL_INTERVAL=8`; whether it is still needed is not measured |
| K. `puts` on a nil-only receiver with the TLS layer | #11129 (test/poly_io_puts_print_string_local.rb); passes (run): rechecks/2026.11.15.7033/r78_puts_nil_io.rb | `Logger#write_now` writes with `@io.write` (rule 78) |
| M. `gets` on STDIN does not show a partial STDOUT line first | #11193 (packages/pty/test/pty_stdout_written_through.rb) | `Console.run` flushes after the banner and every prompt (rule 83) |
| O. `TCPSocket.new` ignores `connect_timeout:` | #11183 (test/tcp_socket_connect_timeout_unanswered.rb); passes (run): `connect_timeout:` raises IO::TimeoutError when the time is up | cybertrain/net/socket.rb connects with `connect_nonblock`, for the request's deadline (rule 72) |
| P. Net::HTTP against a silent TLS peer | #11095 (packages/net/test/net_https_open_timeout.rb); passes (run): a silent TLS peer ends in the timeout set | `HttpClient` does its own handshake and reads |
| Q. `Range` of Time, Date and Float ends | #10998 (test/time_range.rb), #11639 (test/range_boxed_any_ends_is_range.rb); passes (run): the rule 86 programs | nothing left: the validator options and `where` take a Range of any ends (cybertrain/validator.rb, cybertrain/relation.rb); rule 86 is Closed |
| R. A `rescue` arm Spinel does not resolve | #11650 with #11689 and #11690 (test/rescue_path_undefined_constant_raises.rb), for rule 89's shape; passes (run): rules 81 and 89, and rule 70 (2026-12-23) | no upstream test was found for rule 81's shape or rule 70's module alias; rescued classes are spelled from the top (rule 81) and generated arms name only defined classes (rule 89) |
| S. A `yield` passed as an argument runs the block twice | #11643 (test/yield_argument_runs_block_once.rb); passes (run): r90_yield_arg.rb | `Cache`'s fetch family assigns `computed = yield` before the cast (rule 90) |
| T. `exit` on a thread other than main | #10978 (test/thread_exit_raises_in_main.rb); passes (run): r91_exit_thread.rb | the feed supervisor signals through `Background.feeds_failed?` (rule 91) |
| U. A `def` inside a block that never runs | #11683 (test/def_in_block_never_run.rb); passes (run): r93_def_in_block.rb | gen writes a concern's `class_methods` from a copy whose block is blank (rule 93) |
| W. An ivar String passed to a stored lambda | #11801 (test/proc_reader_reach_skips_unrelated_appender.rb, whose first case is W's call shape) and #11860; W itself was never reduced | `Component` passes `"#{@name}"`; the blog was not rebuilt without the copy (rule 97) |
| Y. A lambda written into a module-body ivar | #11800 (test/class_body_ivar_lambda_param.rb); passes (run): r82_module_ivar_lambda.rb | the framework makes its stored lambdas in methods (rule 82) |
| AA. Closure cells made on method entry | #12745 (test/closure_cells_at_capture.rb), in part: a cell is still made on entry when it is used another way or a rescue's setjmp is present | `while` loops stay in place of blocks; the cell counts are not measured on the pin |
| AC. Percent decoding by byte | #11786 (test/uri_decode_non_ascii.rb); passes (run): r49_decode.rb | spinel-http's `Query.decode` copies between escapes (rule 49) |
| AD. `byteindex` at an offset inside a character | #11787 (test/string_byteindex_char_boundary.rb); passes (run): r52_byteindex.rb | spinel-http validates request text up front with `Query.utf8!` (rule 52) |
| AF. `Float#round(n)` on a boxed Float | #11770 (test/float_round_n_boxed_tie.rb); passes (run): r100_float_round.rb | `Cast.round_digits` rounds on the digits of `Float#to_s` (rule 100) |
| AG. `TCPServer.new` on a port in use | 69fb73d001, a master commit with no pull request of its own (test/tcp_server_port_in_use.rb); passes (run): `Errno::EADDRINUSE` | spinel-http's `bind_listener` rescues the errno and raises `PortInUse` |
| AJ. A builtin exception's `superclass` | #11443 (test/class_of_builtin_value_ancestry.rb); passes (run): the rule 104 programs | `ExceptionLineage::BUILTIN_PARENTS` (rule 104) |
| AN. A Time parameter with a nil default | #11447 (test/nil_default_time_param.rb); passes (run): spikes/phase5/nil_default_time.rb | spinel-http's `NO_EXPIRES` default and `Cast.time_or_nil` in cybertrain/cookie_jar.rb (rule 109) |
| AO. A statement `case` and its subject's nil flag | #12334 (test/case_nilable_subject_next_method.rb); passes (run): spikes/phase5/case_nullable_temp.rb | `if` chains in logger.rb, middleware/request_id.rb and cybertrain/test/html_reader.rb (rule 110) |
| AQ. A StringIO written from several threads | #12783 (packages/stringio/test/stringio_threads_write.rb); passes (run): spikes/phase5/stringio_threads.rb, six runs of six | `Logger::LOCK` (rule 116) |
| AZ. Symbol#to_s, `.freeze` and `String#clone` leak | #12115, #12166 and #12784; only the clone has a test (test/string_clone_frozen_collected.rb); passes (run): peak RSS near 4 MB, the `clone` shape included | `Cybertrain::Key.string_of` (rule 125) |

Fixed upstream with no workaround to keep, either because CyberTrain never
had one or because it is removed: 3 (#10257, #10417), 4 (#8702, #10024),
5 (b) (#11646, #11697), A (#10254), C (#10258, #10259, #10524, #10525),
F (#10260), G (#10262), H (#10415), I (#10735, #10786), N (#11184,
#11219), AT (#12626), AU (#12625), AV (#12630), AW (#12629), AY (#12628),
BA (#12782), BB (#12929), rules 48 and 61 (a39414338a), rule 75
(28ddc0a761) and rule 79 (#11137). Each item's section records its test.
N, BB and rule 48 pass (run), and so does AS, which has no workaround and
no fix that names it.

### 2. Open or half fixed upstream

- **BL** (rule 132): the text of a `warn` is mapped (matz/spinel#18730); the
  load path and the tables of a computed require are not, and nothing is
  asked for them: the program looks files up by them.

### 3. No upstream outcome found, not reduced or not confirmed

For each, no commit or test with the item's shape was found up to
matz/spinel a67486ba6e. Z, AE, AP, AR and AS pass (run), so what is left
to ask of them is the test upstream that would keep them passing.

- **Z**: a stored block called with a base-class receiver runs the base
  class's method, not the subclass's override; passes (run,
  rechecks/2026.11.15.7033/r88_stored_block_override.rb). CyberTrain keeps
  block-only methods off its base classes (rule 88, narrowed by rule 111).
- **V**: `strftime` with a built pattern returned the pattern; passes
  (run, 2026-12-23) with the plain call put back. `Strftime.walk` is what
  `time_tag_strftime` and `I18n.l` call (rule 96).
- **X**: type inference that did not converge in examples/blog's
  generator; passes (run, 2026-12-23), and there is no workaround
  (rule 94).
- **7**: a `Mutex` on the request path; never reduced. CyberTrain keeps
  locks off the request path (rule 57).
- **1, 2, E**: 1 has no commit naming its generated-new shape (#8842 holds
  rule 65's argument-list shape), and CyberTrain keeps `SafeString.of` and
  the locals of rules 58 and 65; 2 has its workaround
  removed (`Html.escape` takes `value.to_s`); E is a measurement with no
  reduced program, not repeated on the pin, and nothing in CyberTrain is
  written around it.
- **AE**: `superclass` on a package's exception class; passes (run,
  rechecks/2026.11.15.7033/r54_superclass.rb). The full-name list
  `ClientError::CLIENT_FAULTS` and script/check-client-faults stay (rules
  47, 53, 54).
- **AP**: a Queue taken from an Array of Queues; passes (run,
  spikes/phase5/queue_in_array.rb). #11747 tests only a mixed Array's
  element.
  test/logger_scope.rb passes each Queue as a parameter (rule 117).
- **AR**: a `require` inside a regex literal; passes (run,
  rechecks/differing/require_in_regex.rb). In the pin requires come
  from the parse tree's call nodes only (`sp_load_call`,
  src/spinel_parse.c), but no upstream test holds the shape.
  test/gen_jobs.rb builds the keyword from pieces (rule 122).
- **AS**: `ENV[name]` answering the key; passes (run,
  rechecks/differing/env_nonliteral_key.rb with the framework). The side channel the generated C
  showed (`sp_strbuf_read_pub` setting `_sp_ret_strbuf`) is removed by
  #12115, but no test covers the shape. Nothing in CyberTrain works around
  it.
- **AK**: the C compiler's memory on a very large program; neither a fix
  nor a documented limit was found.
- **BC**: a compile of test/polymorphic.rb that never ended; passes on
  matz/spinel master (run, 2026-12-23). test/polymorphic.rb leaves the
  generator check to test/polymorphic_gen.rb (rule 127).
- **AX**: not a Spinel behaviour (json 2.18.0 does the same); a candidate
  for withdrawal.


### 4. Nothing asked

- **B, D, 6, L, AM** are documented by Spinel. B: ffi_func functions are
  declared under private names and an undeclared call is a build error
  (#10255, docs/FFI.md); CyberTrain declares what it calls under rule 59.
  D: `String#to_i` raises RangeError past 2**63-1 by design (412a2200c8,
  docs/int-overflow.md, docs/limitations.md); CyberTrain length-checks
  digits (rule 25). 6: the system allocator stays the default and
  `allocator = "jemalloc"` is an opt-in (docs/spin.md, fd2e348c33).
  L: a main that only joins counts among `SPINEL_WORKERS` (docs/thread.md,
  da4485a580), which `Application.spinel_workers` allows for. AM: a
  release build's backtrace is the raise point's frame alone
  (docs/limitations.md, 0bfa57e3a2); `--debug` gives the full one. Run: the
  frame that raised is kept, and a builtin's own error (`nil.foo`) has
  none (design.md D163).
- **AB** is documented by Spinel: docs/FFI.md (#11803) says a
  `blocking: true` call holds the green threads that share its worker, and
  offers `offload: true`, which CyberTrain's waiting SQLite calls use
  (cybertrain/db/sqlite_ffi.rb, rule 80). Run: `blocking: true` and no
  option still hold the worker and `offload: true` does not.
  `Socket.getaddrinfo` runs on an offload thread in the pin (#12712) and,
  run, does not hold the worker.
- **AI** passes (run): spikes/phase4b/locale_hash.rb compiles in 3.1 s
  and locale_hash_split.rb in 6.6 s, so nothing is asked of it. #14760
  builds a large typed literal from static tables when its String leaves
  are frozen literals (src/codegen_expr.c, src/repr.c). CyberTrain writes
  locale tables as `fill_<kind>_NN` methods (rule 101).
- **J, AH** are not Spinel defects. J: lib/sp_fiber_ctx.h requires the
  runtime and the program both to be built with AddressSanitizer; the
  frozen-String report found with it is fixed by #11138. AH: the json
  generator's Float form is written on purpose (6975e5797a).
- The two refusals by design ("A refusal of a never-reached class-method
  call", "A refusal inside a block that never runs") stay as questions,
  not requests.

### 5. Build time (added 2026-11-12)

Not a bug: the time an application developer waits. One edit of a
controller is 53 s on a 4-core Linux VM, 44 s of it the analysis, and the
analysis grew 4.2 times while the framework grew 2.3 times. Four things
are asked, in "Build time, measured on 2026-11-12": an
analysis whose cost follows what changed, a staleness check per
executable in spin, a way to give an executable its build flags (or a
split of a unit well under 4 MB), and `spin test` on several files at
once.

## What can go upstream

For each item that still has a workaround in CyberTrain or an open bug,
what can be sent to Spinel. Every status below was read against the pin,
2026.12.21.20494 (matz/spinel a67486ba6e is origin/HEAD, read on
2026-12-22): "fixed upstream" means the fixing commit and its test are an
ancestor of the pin. "Passes (run)" means the item's program printed
CRuby's result in the run of 2026-12-22 (the top of this document). A
fixed or passing item whose workaround is still in the framework keeps
"workaround still in place".

| Item | Workaround it would remove | What can be sent |
| --- | --- | --- |
| K | `Logger#write_now`'s `@io.write` instead of `@io.puts` (rule 78) | Passes (run): rechecks/2026.11.15.7033/r78_puts_nil_io.rb and rechecks/nil_only_puts_openssl.rb. Fixed upstream, workaround still in place: matz/spinel#11129 (8ec94a54ee, test/poly_io_puts_print_string_local.rb), in the pin. Nothing to send |
| 5 (a) | `SPINEL_GC_FULL_INTERVAL=8` in the deploy files | Fixed upstream, workaround still in place: matz/spinel#12747 (4f427bb71f, test/gc_full_cadence_request_garbage.rb) keeps promoted garbage of a few MB from taking the full cadence to every cycle, and is in the pin; aging stays off while the slab is on (lib/sp_gc.c). Whether the Dockerfile setting is still needed has not been measured on the pin |
| 5 (b) | none | Fixed upstream: matz/spinel#11646 (test/gc_one_cpu_sweeps_inline.rb), made stricter by #11697, in the pin. CyberTrain never set `SPINEL_GC_CONC=0`. Nothing to send |
| J | none | Nothing: J is not a Spinel bug. Its report came from a program compiled with AddressSanitizer against a runtime that was not (lib/sp_fiber_ctx.h requires both to be built with it). The frozen-String report found with it is fixed by matz/spinel#11138 (a794e3f2cf, test/string_dedup_outside_slab.rb), in the pin |
| L | `Application.spinel_workers` (`workers + 1` above 1) | Nothing: documented upstream in docs/thread.md (da4485a580): a program whose main only starts and joins threads has N-1 threads of work under `SPINEL_WORKERS=N` and is to be given `N+1`, which is what `Application.spinel_workers` does |
| `"#{v}"` copies | the idioms of rule 56 | Not as stated in the table: CRuby's `"#{s}"` also answers a new, unfrozen String that `<<` does not share with `s`, so the copy can only be skipped where the result is never mutated |
| `str << int` | the idioms of rule 56 | Fixed in the pin for a codepoint below 0x80 (matz/spinel#9342 and 9a79bfef1e, read; "Typing and code generation"); a codepoint of 0x80 or more still allocates. A speed gain, not a correctness fix; not written |
| B, D, 1 | none to remove, all three are permanent rules: B's declarations in cybertrain/db/sqlite_ffi.rb (rule 59), D's length checks before `to_i` (rule 25), and for 1 `SafeString.of` and the locals of rules 58 and 65 | Nothing, by decision (see "Accepted as Spinel constraints"). B: Spinel declares `ffi_func` functions under private names and refuses an undeclared call (matz/spinel#10255, docs/FFI.md). D: `String#to_i` raising past 2**63-1 is by design (docs/int-overflow.md, docs/limitations.md). 1: no commit names the generated-new shape |
| Rule 64 | none (CyberTrain keeps objects out of class variables anyway) | Nothing: fixed upstream by da29fd2ccf (test/cvar_gc_root.rb), in the pin; CyberTrain still keeps objects out of `@@` variables |
| Rule 79 | none | Fixed upstream: matz/spinel#11137 (805a3585, test/yield_block_raises_str_store.rb, the rule's program), with #11143 to #11145 for a block that ends in `exit`, `abort`, `throw` or `next`, in the pin. The rule is Closed |
| Rule 65 | building the allocating argument first, in a local (cybertrain/cli/toolchain.rb) | Nothing known to send: the argument-list shape is held by matz/spinel#8842 (test/path_call_args_rooted.rb), in the pin; the locals stay as a permanent rule |
| N | none (the shape is not in the framework) | Passes (run): its program. Fixed upstream: matz/spinel#11184 (test/hash_return_follows_late_widened_ivar.rb) and #11219 (test/late_hash_widen_holders.rb), in the pin |
| O | none: the non-blocking connect of cybertrain/net/socket.rb (rule 72) stays for the deadline | Passes (run): `connect_timeout:` raises IO::TimeoutError when the time is up. Fixed upstream, workaround still in place: matz/spinel#11183 (acd880f6d2, test/tcp_socket_connect_timeout_unanswered.rb), in the pin. Nothing to send |
| P | none (`HttpClient` stays for the deadline and the address policy) | Passes (run): a peer that accepts and never answers the handshake, or stops during a read, ends in the timeout set, and other threads run meanwhile at `SPINEL_WORKERS=1`. Fixed upstream, workaround still in place: matz/spinel#11095 (dcc46945c2, packages/net/test/net_https_open_timeout.rb), in the pin. Nothing to send |
| Q | none: the validator options and `where` take a Range of any ends (test/validators.rb, test/model_declarations_rails.rb, test/relation_rails_where.rb) | Fixed upstream: matz/spinel#10998 (Time and Date ends, test/time_range.rb) and #11639 (a boxed Range of Float, Time or object ends, test/range_boxed_any_ends_is_range.rb), in the pin. Nothing to send |
| R | none needed: the generator of `run_job` names only classes the program defines (rule 89) | Passes (run): rechecks/2026.11.15.7033/r81_rescue_relative.rb, r89_rescue_gone.rb and r89_rescue_missing.rb, for rules 81 and 89; rule 70's alias was not run. Fixed upstream, in part: rule 89's shape by matz/spinel#11650 (test/rescue_path_undefined_constant_raises.rb) with #11689 and #11690, in the pin. No upstream commit or test was found for rule 81's same-name module shape or rule 70's module alias; those can be reported |
| S | `computed = yield` before `Cast.str(computed)` in cybertrain/cache.rb's fetch family (rule 90) | Passes (run): rechecks/2026.11.15.7033/r90_yield_arg.rb. Fixed upstream, workaround still in place: matz/spinel#11643 (test/yield_argument_runs_block_once.rb), in the pin |
| T | the feed supervisor sets `Background.feeds_failed?` and the `feeds` role's main thread returns the exit status (rule 91) | Passes (run): rechecks/2026.11.15.7033/r91_exit_thread.rb. Fixed upstream, workaround still in place: matz/spinel#10978 (2bad8cbc76, test/thread_exit_raises_in_main.rb), in the pin |
| U | gen writes a concern's `class_methods` as `def self.x` on the concern plus a forwarder, from a copy in gen/concerns/ whose block is blank (rule 93) | Passes (run): rechecks/2026.11.15.7033/r93_def_in_block.rb. Fixed upstream, workaround still in place: matz/spinel#11683 (test/def_in_block_never_run.rb), in the pin; a block that is handed to a method that never uses it defines nothing |
| V | `Strftime.walk`, reached from `Template::Helpers.time_tag_strftime` and `I18n.l`, calls `strftime` with a literal pattern per directive (rule 96) | Passes (run, 2026-12-23) with the plain call put back; the workaround is still in place |
| W | `Component` passes `"#{@name}"`, a fresh local, to `Views.component_builder.call` (rule 97) | Fixed upstream, workaround still in place: matz/spinel#11801 (test/proc_reader_reach_skips_unrelated_appender.rb, W's call shape) and #11860, sent from this project, are in the pin. W itself was never reduced, and the blog was not rebuilt without the copy |
| X | none: `Gen::Runner.run` scans `app/controllers` once and hands the scan to both emitters | Passes (run, 2026-12-23): examples/blog's bin/gen.rb converges with both scans held and handed to both emitters |
| M | `Console.run`'s `flush` after the banner and every prompt (rule 83) | Fixed upstream, workaround still in place: matz/spinel#11193 (820b9a6a6e, packages/pty/test/pty_stdout_written_through.rb), in the pin |
| Y | every stored lambda of the framework is made in a method, not written into a module-body ivar: `Views.default_url_resolver`, `Views.default_helpers_builder`, `Views.default_component_builder` and `Assets.empty_resolver` (rule 82) | Passes (run): rechecks/2026.11.15.7033/r82_module_ivar_lambda.rb. Fixed upstream, workaround still in place: matz/spinel#11800 (test/class_body_ivar_lambda_param.rb, Y's program), in the pin |
| Z | no method that only stored blocks call has a stub on its base class, and `respond_to`, a controller's `content_security_policy` and the Turbo Stream builder run a block at once instead of storing it (rule 88) | Passes (run): rechecks/2026.11.15.7033/r88_stored_block_override.rb. No upstream commit with Z's program as its test was found; which commit changed it is not known |
| AA | the `while` loops that stand in for blocks on the request path (`Interpreter#eval_expr`, `Helpers#nested_url`), and `Response#respell_header` | Fixed upstream, workaround still in place: matz/spinel#12745 (test/closure_cells_at_capture.rb), in the pin, makes a method's closure cells where the closure is built, except where a cell is used another way or a rescue's setjmp is present. The framework's cell counts were not measured on the pin |
| AB | the SQLite calls that wait are `offload: true` (rule 80) | Documented upstream: docs/FFI.md says a `blocking: true` call holds its worker's green threads and offers `offload: true` (matz/spinel#11803, #11857). `Socket.getaddrinfo` runs on an offload thread in the pin (matz/spinel#12712). Run: `blocking: true` and no option still hold the worker and `offload: true` does not; `Socket.getaddrinfo` does not hold it |
| AC | `Query.decode`'s own byte loop around the library decoder (rule 49), in spinel-http | Passes (run): rechecks/2026.11.15.7033/r49_decode.rb, in 1, 2 and 4 ms. Fixed upstream, workaround still in place: matz/spinel#11786 (test/uri_decode_non_ascii.rb), in the pin |
| AD | none (the framework validates the text first, and stays that way; rule 52) | Passes (run): rechecks/2026.11.15.7033/r52_byteindex.rb, rechecks/differing/invalid_utf8.rb and invalid_utf8_shapes.rb. Fixed upstream, workaround still in place: matz/spinel#11787 (test/string_byteindex_char_boundary.rb, the item's own line), in the pin |
| AE | the list of client faults by name, `ClientError::CLIENT_FAULTS`, with `script/check-client-faults` (rules 47, 53, 54) | Passes (run): rechecks/2026.11.15.7033/r54_superclass.rb, rechecks/exception_shapes.rb and rescue_shapes.rb. No upstream commit or test was found that makes `superclass` answer for a package's exception class; upstream status unknown |
| AF | `Cast.round_digits` in place of `Float#round(scale)` (rule 100); kept either way, since it makes a stored decimal the same under both runtimes | Passes (run): rechecks/2026.11.15.7033/r100_float_round.rb. Fixed upstream, workaround still in place: matz/spinel#11770 (test/float_round_n_boxed_tie.rb), in the pin |
| AG | `privileged_denied?` in `Server#bind_listener`, in spinel-http | Passes (run): its program prints `Errno::EADDRINUSE`; a privileged port was not tried. Fixed upstream, workaround still in place: 69fb73d001 (test/tcp_server_port_in_use.rb), a direct commit with no pull request of its own, in the pin. Nothing to send |
| AH | none | Not a Spinel defect: Spinel writes these Floats as the json generator does, on purpose (6975e5797a, packages/json/test/json_float_format.rb). A difference in form with CRuby 3.3's json, to be mentioned with AF rather than reported alone |
| AI | gen/locales.rb fills its Hash through methods of at most 50 stores (rule 101) | Passes (run): spikes/phase4b/locale_hash.rb compiles in 3.1 s and locale_hash_split.rb in 6.6 s; not measured in an application. matz/spinel#14760, in the pin, builds a large typed literal from static tables when its String leaves are frozen literals (src/codegen_expr.c, src/repr.c). Nothing to send |
| AJ | `ExceptionLineage::BUILTIN_PARENTS` and the `Errno::` prefix in `assert_raises` and `rescue_from` (rule 104) | Passes (run): the rule 104 programs of rechecks/2026.11.15.7033/ and rechecks/builtin_superclass_*.rb. Fixed upstream, workaround still in place: matz/spinel#11443 (7d36f11960, test/class_of_builtin_value_ancestry.rb), in the pin |
| AK | the framework's suite kept one program per file (design D34, D83) | No fix and no documented limit was found in the Spinel sources; a measurement (spikes/phase5/bundle_suite.sh), to be mentioned as a cost, not reported alone |
| AL | `ToolBinary.fresh?` decides whether gen is rebuilt (rule 108) | Nothing left to send: matz/spinel#18235 is in the pin |
| AM | the test runner names a test by its `test` line (rule 107) | By design: docs/limitations.md documents that a release build's backtrace is the raise point's frame alone (0bfa57e3a2) and `--debug` gives the full one. Run: the frame that raised is kept, and a builtin's own error (`nil.foo`) has none (design.md D163) |
| AN | the sentinel default `Cookies::NO_EXPIRES` in spinel-http and `Cast.time_or_nil` in cybertrain/cookie_jar.rb (rule 109) | Passes (run): spikes/phase5/nil_default_time.rb. Fixed upstream, workaround still in place: matz/spinel#11447 (5e4acba267, test/nil_default_time_param.rb), in the pin |
| AO | an `if` chain in `HtmlReader.parse` instead of a statement `case` (rule 110) | Passes (run): spikes/phase5/case_nullable_temp.rb. Fixed upstream, workaround still in place: matz/spinel#12334 (5f9e81dfc, test/case_nilable_subject_next_method.rb), in the pin |
| AP | no Queue is kept in an Array (rule 117) | Passes (run): spikes/phase5/queue_in_array.rb. No upstream test of a Queue taken from an Array of Queues was found (matz/spinel#11747 tests only a mixed Array's element); such a test can be sent |
| AQ | `Logger::LOCK` around every log write (rule 116) | Passes (run): spikes/phase5/stringio_threads.rb, six runs of six. Fixed upstream, workaround still in place: matz/spinel#12783 (a4a7c6c52, packages/stringio/test/stringio_threads_write.rb), in the pin |
| AR | test/gen_jobs.rb builds the word `require` from pieces (rule 122) | Passes (run): spikes/rechecks/differing/require_in_regex.rb. In the pin, requires come from the parse tree's call nodes only (src/spinel_parse.c); no upstream test holds a require inside a regex literal, and such a test can be sent |
| AS | none (nothing guards the reads; rule 123) | Passes (run): spikes/rechecks/differing/env_nonliteral_key.rb, built with the framework, prints `set: 0.0.0.0`. The side channel the item's generated C showed (`sp_strbuf_read_pub` setting `_sp_ret_strbuf`) is removed upstream by d509dadcc2 (matz/spinel#12115), in the pin; no test covers the shape |
| BD | the busy handler's hand-back of its pool thread every millisecond (cybertrain/db/sqlite_ffi.rb, design.md D175) | Nothing left to send: matz/spinel#17177 is in the pin |

The other rules of spikes/NOTES.md are in one of the tables of "Everything
on main, in one place".

## Status at a glance

The present pin is the tag @@TAG@@ (`Cybertrain::SPINEL_TAG`). BN to BY were
run on a master it contains ("Run on 2027-01-02"), AL, BD to BG, BI to BL and rule
114 on 2026.12.26.20500 ("Run on 2026-12-26"). For the rest, the
matz/spinel sources were read on 2026-12-22 at commit a67486ba6e (origin/HEAD)
and at the pin, and the programs of "Status by rule", "Run on 2026-12-22",
were run, as the top of this document says. A status that says "read" rests
on the fixing commit and its test in the checkout, and a program it names
is the one the test holds, not one that was run; a status that says "run"
says what the item's program printed.

A row that names no reading of the pin keeps the last result recorded for
it.

| Item | Status at the pin |
| --- | --- |
| 1. A generated `new` frees its own arguments | Read only, upstream unknown: no Spinel commit names the generated-new shape. Rule 65's argument-list shape is held by #8842 (test/path_call_args_rooted.rb, in the pin), and CyberTrain keeps `SafeString.of` and the locals of rules 58 and 65, both marked Permanent. |
| 2. A `to_s`-only parameter narrowed to one caller's type | Read only: no Spinel commit was found that fixes the narrowing. `Html.escape` (cybertrain/html.rb) has no `case value when String` and takes `str = value.to_s`, and rule 56 is marked Closed for this item. Closed ("Item register"). |
| 3. An Array assigned to a wider local is copied | Read only: fixed by matz/spinel #10257, whose test/array_conditional_alias_widening.rb is the item's program; the case of 17 or more arms is #10417. Both are ancestors of 2026.12.21.20494, and CyberTrain never had a workaround. Closed ("Item register"). |
| 4. Parking a fiber goes through the monitor thread | Read only: the monitor wake-ups are cut by matz/spinel #8702 and #10024, both ancestors of 2026.12.21.20494. No upstream test measures the futex count, and CyberTrain never had a workaround. Closed ("Item register"). |
| 5 (a). At one worker, most collections are full | Read only: the collapse to every collection full is addressed by matz/spinel #12747 (test/gc_full_cadence_request_garbage.rb), an ancestor of 2026.12.21.20494. CyberTrain's Dockerfiles still set `SPINEL_GC_FULL_INTERVAL=8`, and no run on the pin has measured whether that is still needed. |
| 5 (b). At one worker, the sweep is handed to another thread | Read only: fixed by matz/spinel #11646 (test/gc_one_cpu_sweeps_inline.rb, made stricter by #11697), both ancestors of 2026.12.21.20494. CyberTrain never set `SPINEL_GC_CONC=0`. |
| 6. The system allocator | Read on origin/HEAD and the pin: Spinel's docs/spin.md keeps the system allocator as the default by choice and offers jemalloc through the manifest's `allocator` field (fd2e348c33), with its own slab allocator on by default (d43371a801); CyberTrain's generated spin.toml offers jemalloc as a commented-out line; not measured on the pin. |
| 7. A `Mutex` on the request path stalls for seconds | Read, upstream unknown: not reduced and not retried on the pin; no upstream commit with a test of this shape was found in Spinel's Mutex and scheduler history, and CyberTrain keeps locks off the request path under rule 57 (cybertrain/template/helpers.rb `Helpers.route_key`). |
| `String#to_sym` searches linearly | Read: fixed; the pin's generated `sp_sym_intern_n` looks the name up in a hash table (src/codegen.c, "Typing and code generation"). |
| `"#{v}"` copies a String | Not looked up on the pin; last recorded on 2026.11.04.7026 as yes (the generated C allocates and copies). |
| A. Block call inside `instance_eval` is `NoMethodError` | Read: fixed upstream by #10254 (52e01f920b), whose test/instance_eval_bare_call_block_params.rb is the item's Mapper program, and the commit is in the pin; CyberTrain never worked around it. Closed ("Item register"). |
| B. `ffi_func` declared under another name | Read on origin/HEAD and the pin: Spinel declares `ffi_func` functions under private asm-labelled names and makes an undeclared call a build error (#10255, 8dae0fd04f, test/reject/ffi_source_undeclared_call.rb), as docs/FFI.md documents; CyberTrain declares what it calls in cybertrain/db/sqlite_ffi.rb under rule 59. |
| C. Generated C that does not compile | Read: fixed upstream by #10258, #10259 and, for the refusal, #10525 and #10524, all ancestors of the pin with tests of the item's shapes; CyberTrain's test/template_engine.rb, test/client.rb and test/router.rb are written the plain way. Closed ("Item register"). |
| D. `String#to_i` raises `RangeError` on overflow | Read: by design upstream; 412a2200c8, in the pin, makes `String#to_i` raise `RangeError` past 2**63-1, and Spinel's docs/int-overflow.md and docs/limitations.md document it; CyberTrain length-checks digits before `to_i` under rule 25 (e.g. `HttpClient.content_length` in cybertrain/http_client.rb). |
| E. More allocation per request | Read: E is a measurement with no reduced program; no upstream commit or test was found that addresses it, it has not been measured on the pin 2026.12.21.20494, and nothing in CyberTrain is written around it. |
| F. A call whose result is always nil is dropped | Read: the fix, matz/spinel #10260 (c624e3632b, test/nil_call_argument_keeps_side_effects.rb), is an ancestor of the pin 2026.12.21.20494, and nothing in CyberTrain cites rule 126, though that rule's last line is not set to "Closed". F is closed ("Item register"). |
| G. `<<` of a binary String keeps UTF-8, then a Regexp raises | Read: the fix, matz/spinel #10262 (9bd5148fd0, test/str_append_binary_encoding.rb, which holds G's program), is an ancestor of the pin 2026.12.21.20494, and CyberTrain never worked around it. Closed ("Item register"). |
| H. A forwarded block's value loses an application class | Read: the fix, matz/spinel #10415 (a9b673aed5, test/block_forward_value_class.rb), is an ancestor of the pin 2026.12.21.20494; test/db_with_value.rb uses `DB.with`'s own value directly and rule 77 is Closed. Closed ("Item register"). |
| I. A constant written `Array.new(n) { Obj.new }` is refused | Read: the fixes, matz/spinel #10735 (711c13241e) and #10786 (f14fd540a0), with tests test/object_array_constant_array_new.rb and test/object_array_constant_path_array_new.rb, are ancestors of the pin 2026.12.21.20494, and cybertrain/controller.rb writes `NO_SKIPS` in the plain form. Closed ("Item register"). |
| J. With the slab off, AddressSanitizer finds a thread's captured variables freed before it runs | Read: J is not a Spinel behaviour, since lib/sp_fiber_ctx.h at the pin requires the runtime and the program both to be built with AddressSanitizer and the report came from a mixed build; the frozen-String report found with it is fixed by #11138 (a794e3f2cf), which the pin carries, and CyberTrain never worked around either. Closed as withdrawn ("Item register"). |
| `OpenSSL::Digest#to_s` is untyped | Read: fixed by matz/spinel #10256 (a7c7367a15, packages/openssl/test/openssl_digest_to_s_string.rb), an ancestor of the pin. |
| Two shapes found in review (a Hash through a chain of locals into a constant; a `case` of 17 or more Array arms) | Read: both are fixed upstream and in the pin, the Hash through a chain of locals by matz/spinel #10416 (923382ed1f, test/const_hash_seed_widened_by_store.rb) and the `case` of 17 or more arms by #10417 (see item 3). |
| K. `puts` on a nil-only receiver does not compile with the TLS layer in the program | Passes (run): rechecks/2026.11.15.7033/r78_puts_nil_io.rb and rechecks/nil_only_puts_openssl.rb print CRuby's result. Fixed upstream by matz/spinel #11129 (8ec94a54ee, test/poly_io_puts_print_string_local.rb), in the pin; `Logger#write_now` still writes with `@io.write` under rule 78. |
| L. `SPINEL_WORKERS=N` counts main, which a server keeps waiting | Documented upstream in docs/thread.md (da4485a580, in the pin 2026.12.21.20494 and on origin/HEAD): a main that only joins counts among `SPINEL_WORKERS`, so such a program is given N+1, which is what `Application.spinel_workers` does (read, not run). |
| Rule 79. A rescuing method's value, from a block that only raises, does not compile when appended | Rule 79 is fixed upstream by matz/spinel #11137 (805a3585, test/yield_block_raises_str_store.rb, which holds the rule's program), and that commit is an ancestor of the pin 2026.12.21.20494; CyberTrain writes the shape plainly in test/console.rb and the rule is closed (read); rechecks/2026.11.15.7033/r79_raise_block.rb prints CRuby's result (run). |
| M. `gets` on STDIN does not flush a partial STDOUT line first | Fixed upstream by matz/spinel #11193 (820b9a6a6e, packages/pty/test/pty_stdout_written_through.rb), which is in the pin 2026.12.21.20494 (read, not run); `Console.run` still flushes after its banner and every prompt under rule 83. |
| N. A method's return type does not follow an ivar widened through an `attr_accessor` writer | Passes (run): its program prints CRuby's result. Fixed upstream by matz/spinel #11184 (ec77509765, test/hash_return_follows_late_widened_ivar.rb) and #11219 (7500fba076, test/late_hash_widen_holders.rb), both in the pin; CyberTrain has no workaround for it. |
| O. `TCPSocket.new` ignores `connect_timeout:` | Passes (run): `connect_timeout:` raises IO::TimeoutError when the time is up. Fixed upstream by matz/spinel #11183 (acd880f6d2, test/tcp_socket_connect_timeout_unanswered.rb), in the pin; cybertrain/net/socket.rb keeps its `connect_nonblock` connect for the request's deadline. |
| P. Net::HTTP against a TLS peer that never answers does not return at the timeout | Passes (run): a peer that accepts and never answers the handshake, or stops during a read, ends in the timeout set, and other threads run meanwhile at `SPINEL_WORKERS=1`. Fixed upstream by matz/spinel #11095 (dcc46945c2, packages/net/test/net_https_open_timeout.rb), in the pin; `HttpClient` still does its own handshake and reads, for its deadline and its address policy. |
| Q. A Range of Time or Date raises at construction; a Float Range is not a Range once boxed | Passes (run): the rule 86 programs of rechecks/2026.11.15.7033/, rechecks/float_range_boxed.rb and container_shapes.rb print CRuby's result. Fixed upstream by matz/spinel #10998 (Time and Date ends, test/time_range.rb) and #11639 (boxed Float Range, test/range_boxed_any_ends_is_range.rb), both in the pin. Closed on 2026-12-27: `where` and the validator options take a Range of any ends. |
| R. A `rescue` arm naming an undefined qualified class matches by its last segment, or swallows every exception | Passes (run) for rules 81 and 89: rechecks/2026.11.15.7033/r81_rescue_relative.rb, r89_rescue_gone.rb and r89_rescue_missing.rb print CRuby's result, and a `rescue` arm naming an undefined constant raises NameError from the arm. Rule 89's shape is fixed upstream by matz/spinel #11650 (test/rescue_path_undefined_constant_raises.rb, with #11689 and #11690), in the pin; no upstream commit or test was found for rule 81's same-name module shape or rule 70's module alias, which was not run; CyberTrain still spells rescued classes from the top and generates rescue arms only for defined classes. |
| S. A `yield` passed as an argument runs the block twice when blocks differ in type | Passes (run): rechecks/2026.11.15.7033/r90_yield_arg.rb prints CRuby's result. Fixed upstream by matz/spinel #11643 (test/yield_argument_runs_block_once.rb, the `C.str(yield)` shape), in the pin; cybertrain/cache.rb's fetch family still assigns `computed = yield` before the cast (rule 90). |
| T. `exit` on a thread other than the main one ends only that thread | Passes (run): rechecks/2026.11.15.7033/r91_exit_thread.rb prints CRuby's result. Fixed upstream by matz/spinel #10978 (2bad8cbc76, test/thread_exit_raises_in_main.rb), in the pin; the feed supervisor still signals through `Background.feeds_failed?` and the feeds role's main thread returns the status (rule 91). |
| U. A `def` inside a block that never runs defines the method anyway | Passes (run): rechecks/2026.11.15.7033/r93_def_in_block.rb prints CRuby's result. Fixed upstream by matz/spinel #11683 (test/def_in_block_never_run.rb, rule 93's program), in the pin; gen still writes a concern's `class_methods` as `def self.x` plus a forwarder from a copy whose block is blank (cybertrain/generator/concerns_emitter.rb). |
| V. `strftime` with a built pattern on a Time or Date returns the pattern | Passes (run, 2026-12-23): with the plain call put back, a program with the whole framework formats a Time and a Date with a built pattern. `Strftime.walk` is still what `time_tag_strftime` and `I18n.l` call (rule 96). |
| W. An ivar String passed to a stored lambda is refused | Read: fixed upstream, workaround still in place: the pin carries matz/spinel #11801 and #11860, and the test of #11801 (test/proc_reader_reach_skips_unrelated_appender.rb) is W's call shape; W itself was never reduced and the blog was not rebuilt without the copy, so `Component` still passes `"#{@name}"` (rule 97). |
| Y. A lambda written into a module-body ivar never learns its parameter's type | Passes (run): rechecks/2026.11.15.7033/r82_module_ivar_lambda.rb prints CRuby's result. Fixed upstream by matz/spinel #11800, whose test (test/class_body_ivar_lambda_param.rb) is Y's program, in the pin; the framework still makes its stored lambdas in methods (rule 82). |
| Z. A stored block called with a base-class receiver runs the base class's method, not the override | Passes (run): rechecks/2026.11.15.7033/r88_stored_block_override.rb prints CRuby's result. No upstream commit with Z's program as its test was found; the framework still keeps block-only methods off its base classes (rule 88, narrowed by rule 111). |
| Rule 66. Direct appends to a String local lose what a helper appended through a parameter | Passes (run): a small program of the rule's shape prints CRuby's result. PR #8259 (commit 9d1db5c45b, test test/strbuf_accumulator_lent.rb), in the pin, makes a helper's append through a parameter reach a String local that is also appended to directly. No upstream fix was found for the `def name` half, and CyberTrain keeps `TimeZone#zone_name` and its buffer habits (cybertrain/time_zone.rb, cybertrain/test/http_receiver.rb). |
| X. Type inference does not converge in examples/blog's generator | Passes (run, 2026-12-23): examples/blog's bin/gen.rb converges, and nothing is written around X (rule 94). |
| AA. A method that holds a block allocates its closure cells on entry | Read: fixed upstream, workaround still in place: matz/spinel #12745 (in the pin, test/closure_cells_at_capture.rb) makes a method's closure cells where the closure is built instead of on entry, except when a cell is used another way or a rescue's setjmp is present; the framework's while loops remain, and its cell counts were not measured on the pin. |
| AB. A foreign call holds its OS worker, with or without `blocking: true` | Documented upstream, workaround still in place: docs/FFI.md says a `blocking: true` call holds its worker's green threads and offers `offload: true`, which CyberTrain's waiting SQLite calls use. Run: rechecks/2026.11.15.7033/r80_ffi_blocking.rb and r80_ffi_none.rb print `ticks=1` at `SPINEL_WORKERS=1` and r80_ffi_offload.rb `ticks=10`; `Socket.getaddrinfo` runs on an offload thread in the pin (matz/spinel #12712, lib/sp_net.c) and does not hold the worker; a SQLite read whose later rows are slow holds it, since those steps are plain calls. |
| AC. `URI.decode_www_form_component` is quadratic on non-ASCII text | Passes (run): rechecks/2026.11.15.7033/r49_decode.rb prints CRuby's result, in 1, 2 and 4 ms. The fix, matz/spinel #11786 (merge 173c9378f0, test test/uri_decode_non_ascii.rb), is in the pin, and the byte-chunk decode in spinel-http's `Query.decode` (rule 49) is still in place. |
| AD. `String#byteindex` accepts an offset inside a character | Passes (run): rechecks/2026.11.15.7033/r52_byteindex.rb, rechecks/differing/invalid_utf8.rb and invalid_utf8_shapes.rb print CRuby's result. The fix, matz/spinel #11787 (merge 84aa303b1a), is in the pin, and its test test/string_byteindex_char_boundary.rb holds the item's own byteindex line. spinel-http still validates request text up front with `Query.utf8!` (rule 52). |
| AE. `Class#superclass` on a package's exception class is NoMethodError | Passes (run): rechecks/2026.11.15.7033/r54_superclass.rb, rechecks/exception_shapes.rb and rescue_shapes.rb print CRuby's result. No upstream commit or test was found that makes `superclass` answer for a package's exception class. The full-name list `ClientError::CLIENT_FAULTS` and script/check-client-faults (rules 47, 53, 54) are still in place. |
| AF. `Float#round(n)` on a Float narrowed by a `case` rounds the binary product | Passes (run): rechecks/2026.11.15.7033/r100_float_round.rb prints CRuby's result. The fix, matz/spinel #11770 (merge 8cceb08f6e, test test/float_round_n_boxed_tie.rb), is in the pin, and `Cast.round_digits` still rounds on the digits of `Float#to_s` (rule 100). |
| AG. `TCPServer.new` on a port in use raises `Errno::ECONNREFUSED` | Passes (run): its program prints `Errno::EADDRINUSE`; a privileged port was not tried. 69fb73d001, a direct master commit with no pull request of its own (test test/tcp_server_port_in_use.rb), is in the pin, and `Server#bind_listener` with `privileged_denied?` in spinel-http is still in place. |
| AH. `JSON.generate` writes a Float in another form than CRuby's | Read only: Spinel writes these Floats as the json generator does on purpose (6975e5797a, test packages/json/test/json_float_format.rb, in the pin), so this is not a Spinel defect, and CyberTrain never had a workaround for it. |
| AI. A large Hash literal constant takes cc 13 s | Passes (run): spikes/phase4b/locale_hash.rb compiles in 3.1 s and locale_hash_split.rb in 6.6 s, so the split costs time there; not measured in an application. PR #14760 (479e552fad, test/typed_literal_static_table.rb, in the pin) builds a typed Hash or Array literal of 256 or more constant rows from static tables when its String leaves are frozen literals, and at the pin the String literals of every file are frozen (src/spinel_parse.c). CyberTrain keeps writing locale tables as fill methods (rule 101). |
| AJ. `Class#superclass` on Ruby's own exception classes is NoMethodError (with a package required or a module defined) | Passes (run): the rule 104 programs of rechecks/2026.11.15.7033/ and rechecks/builtin_superclass_*.rb print CRuby's result. Fixed upstream by PR #11443 (7d36f11960, test/class_of_builtin_value_ancestry.rb), in the pin; CyberTrain still keeps the `BUILTIN_PARENTS` table in cybertrain/exception_lineage.rb (rule 104). |
| AK. The C of a very large program needs more memory to compile than its front end | Upstream unknown: neither a fix nor a documented limit was found in the Spinel sources (read, not run); the item rests on the 2026.11.04.7026 measurement with spikes/phase5/bundle_suite.sh. |
| AL. `spin run gen` rebuilds the generator when a test file changes | **Passes (run)**: fixed by matz/spinel#18235. CyberTrain still checks the binary's freshness itself (ToolBinary.fresh?, rule 108). |
| AM. A release build has no backtrace | Documented as a limitation in Spinel's docs/limitations.md: a release build answers only the raise point's frame (0bfa57e3a2, in the pin) and `--debug` gives the full backtrace. Run, from a small program: the frame that raised is kept (`file:line:in 'Class#method'`, a `Hash#fetch` error's included), and a builtin's own error (`nil.foo`, `Array#fetch`, `Integer()`) has none (design.md D163). CyberTrain still names a failing test by its `test` line (rule 107). |
| AN. A parameter defaulting to nil, given a plain Time by a caller, is a non-nullable Time | Passes (run): spikes/phase5/nil_default_time.rb prints CRuby's result. Fixed upstream by PR #11447 (5e4acba267, test/nil_default_time_param.rb), in the pin; the `NO_EXPIRES` default in spinel-http and the `Cast.time_or_nil` calls in cybertrain/cookie_jar.rb stay (rule 109). |
| AO. A statement `case` on a plain Integer takes an earlier nullable case's temporary number | Passes (run): spikes/phase5/case_nullable_temp.rb compiles and prints CRuby's result. Fixed upstream by matz/spinel #12334 (5f9e81dfc, test test/case_nilable_subject_next_method.rb), in the pin; rule 110's if chains stay in the framework. |
| AP. `pop(timeout:)` on a Queue that was put in an Array is `Array#pop` | Passes (run): spikes/phase5/queue_in_array.rb prints CRuby's result. No upstream test of a Queue taken from an Array of Queues was found (matz/spinel #11747 tests only a mixed Array's element); rule 117's workaround in test/logger_scope.rb stays. |
| AQ. Four threads writing one StringIO with no lock crash the program | Passes (run): spikes/phase5/stringio_threads.rb prints CRuby's result in six runs of six. Fixed upstream by matz/spinel #12783 (a4a7c6c52, test packages/stringio/test/stringio_threads_write.rb), in the pin; `Logger::LOCK` stays in cybertrain/logger.rb. |
| AR. A require-shaped line inside a regex literal is read as a require | Passes (run): spikes/rechecks/differing/require_in_regex.rb prints CRuby's result. In the pin requires come from the parse tree's call nodes only (`sp_load_call`, src/spinel_parse.c; the inline load model is gone since 1151b431d), and no upstream test holds a require inside a regex literal; test/gen_jobs.rb's split keyword stays. |
| AS. `ENV[name]` with a key held in a variable can answer the key | Passes (run): spikes/rechecks/differing/env_nonliteral_key.rb, built with the framework, prints `set: 0.0.0.0`. The side channel the item's generated C showed (`sp_strbuf_read_pub` setting `_sp_ret_strbuf`) is removed upstream by d509dadcc2 (matz/spinel #12115), in the pin, and no test covers the shape; nothing in CyberTrain works around it. |
| AT. `File#stat` on an open File stats its path, not the descriptor | Fixed upstream by matz/spinel #12626 (test test/file_instance_stat_reads_descriptor.rb), which is in the pin 2026.12.21.20494 (read); spikes/phase5/flock_fstat.rb prints CRuby's result (run); `CLI::BuildLock#same_file?` takes `f.stat` with no `IO.for_fd`, and rule 112 is closed. AT is closed ("Item register"). |
| AU. `String#strip` on a String with an invalid byte returns it | Fixed upstream by matz/spinel #12625 (d8b2d3f378, test/strip_invalid_utf8_raises.rb), which is in the pin 2026.12.21.20494; rechecks/differing/invalid_utf8.rb prints CRuby's result (run). Closed ("Item register"). |
| AV. A class used above its definition runs, where CRuby raises NameError (rule 17) | Fixed upstream by matz/spinel #12630 (298116edff, test/class_read_before_header_raises.rb), which is in the pin 2026.12.21.20494; rechecks/differing/class_before_definition.rb prints CRuby's result (run). Closed ("Item register"). |
| AW. `IO#gets` on a socket answers a UTF-8 character String; socket bytes append to a UTF-8 String where CRuby raises (rule 27) | Fixed upstream by matz/spinel #12629 (a3ddbf3fb7, test/socket_bytes_append_incompatible.rb, which covers `gets` and the append), in the pin 2026.12.21.20494; rechecks/differing/socket_bytes.rb prints CRuby's result (run). Closed ("Item register"). |
| AX. `JSON.parse` does not count an innermost empty Array or Object against the nesting limit | Not a Spinel behaviour: json 2.18.0, which Spinel's package follows and CRuby 4.0 bundles, does not count an innermost empty container either; the difference recorded was with CRuby 3.3.6's json 2.7.2. A candidate for withdrawal. |
| AY. A rescuing method given a raising method and a raising lambda's call as blocks does not compile (rule 124) | Fixed upstream by matz/spinel #12628 (ac8834fd8a, test/yield_block_const_void_call_poly_slot.rb, the item's program), in the pin 2026.12.21.20494, and the typed values are gone from cybertrain/console.rb; rechecks/differing/raising_helper_beside_lambda.rb prints CRuby's result (run). Closed ("Item register"). |
| AZ. A frozen String made at run time is never freed, and `Symbol#to_s` makes one at every call | Passes (run): its programs stay near 4 MB of peak RSS, the `clone` shape included. `Symbol#to_s` is fixed upstream by matz/spinel #12115, `.freeze` of a String made at run time by #12166 and `String#clone` of a frozen String by #12784 (test/string_clone_frozen_collected.rb, the only one with a test), all in the pin; `Cybertrain::Key.string_of` stays (rule 125). |
| BA. A collection inside `Thread.new` reads the byte in front of the file name's C literal | Read: fixed upstream by matz/spinel #12782 (1a0ca2563, test/thread_spawn_birth_file_not_rooted.rb), in the pin; CyberTrain never had a workaround. |
| BB. An offloaded call that ends before its caller looks leaves its wake byte | Passes (run): spikes/rechecks/2026.11.15.7033/bb_offload_stale_byte.rb leaves no pipe holding a byte through 1,000,000 instant calls (stopped at its time limit). Fixed upstream by matz/spinel #12929 (6d13736c1, test/ffi_offload_wake_byte.rb, tightened by #13016), in the pin; CyberTrain never had a workaround, and rule 80's offloaded SQLite waits have the fix under them. |
| BC. Compiling test/polymorphic.rb beside the generator's enum scanner never ends | Fixed upstream after 2026.12.07.16714: the program builds in 38 s on matz/spinel master 16360dc5d (run, 2026-12-23). test/polymorphic.rb still leaves the generator check to test/polymorphic_gen.rb (rule 127). |
| BD. The offload pool counts a thread it has just woken as idle | **Passes (run)**, `bad=0`: fixed by matz/spinel#17177. CyberTrain's busy handler still gives its pool thread back every millisecond (cybertrain/db/sqlite_ffi.rb, design.md D175). |
| BE. An instance variable in a stored block run with `instance_exec` reads nil | **Passes (run)**, closed: matz/spinel#18203. Blocks take their receiver (rule 2). |
| BF. A class method's `super` into an extended module's method runs for the superclass when called on a subclass | **Passes (run)**, closed: matz/spinel#18206 and #18614. Generated STI subclasses define the methods themselves, for Ruby's own lookup (rule 128). |

## Status by rule

What is known of each rule against the present pin, 2026.12.21.20494. A
row rests on the run of 2026-12-22 (the top of this document) where it
says so, and on reading otherwise: the checkout of matz/spinel (read up to
a67486ba6e, 2026-12-22) for the commits, tests and documents it names, and
the code of this repository where the row names it. "Run on 2026-12-22",
after the table, lists what was run. The numbers are
the rules of [spikes/NOTES.md](../spikes/NOTES.md); "Item register" says
which item a rule belongs to. "Status N", in a comment or a document of this
repository, means row N of the table here. Paths that begin `rechecks/` are
under `spikes/`.

A row says one of these:

- **Passes (run)**: the rule's program, or a small program of its shape,
  printed CRuby's result in the run. What the reading found follows.
- **Still there (run)**: the program still shows the behaviour.
- **Fixed upstream**: a matz/spinel commit with a test of the rule's shape is
  an ancestor of the pin. The test is named; the rule's program itself was
  not run.
- **Documented upstream**: Spinel's documents give the behaviour as its design
  or as a limitation.
- **No upstream fix found**: no commit or test of the rule's shape was found.
  This is not a claim that the behaviour is gone or still there.
- **Open**: the pin's code, read, still has the behaviour.
- **Not a Spinel item**: ordinary Ruby, or a record of a form that works.

Compiler evidence and project policy are separate. A fix upstream is not a
licence to drop an active workaround: keep it until a dedicated change
removes it with a test of the affected framework shape. Rule 77 is already
retired; capability notes, ordinary Ruby behaviour and historical measurements
are not blanket coding prohibitions. For a rule with several observations,
a fixed subcase does not clear the rest. See spikes/NOTES.md, "Maintaining
this inventory", for the evidence needed to change a status.

| Rule | On 2026.12.21.20494 |
| --- | --- |
| 1 | Documented in the pin's docs/limitations.md (a computed send reaches only names the program spells). Run: a computed `send`, `respond_to?`, `instance_variable_get`, `const_get` and `method_missing` match CRuby in small programs, rechecks/dispatch_shapes.rb and define_method_shapes.rb print CRuby's output, and `define_method` with a computed name in an instance method is refused; there is no `eval` and no `ripper`. Rule 1 stays as the framework's permanent policy, and cybertrain/ calls none of those methods with a computed name. |
| 2 | **Changed (run)**: rechecks/2026.11.15.7033/r02_instance_exec_stored.rb compiles and prints `7`: a stored block handed to `instance_exec` reaches the receiver's methods, but an instance variable in it reads nil without an error (BE). The pin's docs/limitations.md documents NotImplementedError for a `self` read nested in a block an `instance_exec` runs that the compiler cannot trace. Rule 2 stays permanent, and the framework hands the receiver to its stored blocks as an argument. |
| 3 | **Passes (run)**: rechecks/dispatch_shapes.rb prints CRuby's output. Fixed upstream in matz/spinel 1ba7c1432b (issue #4514, test/subclass_only_method_with_args.rb: a base-class method calling a hook with arguments that only the subclasses define no longer crashes the compiler), which the pin contains; CyberTrain keeps its base stubs (cybertrain/model.rb `def read_attribute(name) = nil`). |
| 4 | **Passes (run)**: rechecks/dispatch_shapes.rb section 4 prints CRuby's output. No upstream commit was found that fixes it, and CyberTrain keeps its String-keyed class registries (cybertrain/model.rb). |
| 5 | **Passes (run)**: the base chain method returning `self` in rechecks/dispatch_shapes.rb section 5 prints CRuby's output. Upstream documents no such limitation, and CyberTrain keeps the subclass wrappers of cybertrain/relation/typed.rb. |
| 6 | **Passes (run)**: the `Method` objects in an Array and a Hash of rechecks/dispatch_shapes.rb section 6 print CRuby's output. No upstream fix was found, and CyberTrain stores lambdas and makes no Method objects. |
| 7 | **Passes (run)**: the direct Time assignment to a nil-initialised ivar in rechecks/type_shapes.rb section 7 prints CRuby's output. No upstream fix was found, and the generated models still assign Times through Cast.time_or_nil (cybertrain/generator/models_emitter.rb). |
| 8 | **Passes (run)**: the Times taken from an Array and from a Hash in rechecks/type_shapes.rb section 8 reach `when Time` as under CRuby. No upstream fix was found, and the `when Time` arms that come first stay where they have a body of their own (cybertrain/dev/error_page.rb, cybertrain/console/printer.rb). |
| 9 | **Passes (run)**: the unseeded-ivar section of rechecks/type_shapes.rb prints CRuby's output, and unseeded `[]` and `{}` in a controller built with the framework answer what CRuby would. No matz/spinel commit was found whose test is rule 9's shape, and the seeded-and-emptied containers that cite rule 9 are still throughout cybertrain/. |
| 10 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. No matz/spinel commit or test was found for one method name shared by unrelated classes with different return types, and the distinct framework-internal names that cite rule 10 are still in cybertrain/ (migration.rb, template/ast.rb, template/inode.rb, params.rb). |
| 11 | No upstream fix found, nothing run: no matz/spinel commit was found for the boxing a nil-initialised local causes, the generated C was not looked at on the pin, and the typed sentinels that cite rule 11 are still in cybertrain/cast.rb, relation.rb and generator/model_validation.rb. |
| 12 | **Passes (run)**: rechecks/value_shapes.rb prints CRuby's output, and `k, v = split` in a controller built with the framework answers what CRuby would. matz/spinel's tests of `k, v = s.split("=", 2)` (test/issue_3164.rb, test/issue_2927.rb) are older than the 2026.09.12 build on which rule 12 was seen, so no fixing commit is known, and the indexing that cites rule 12 is still in cybertrain/db/sqlite/cli.rb. |
| 13 | Documented upstream: the pin's docs/limitations.md gives frozen String literals as Spinel's design, with no opt-out (matz, 2026-12-14), so rule 13 is a documented Spinel constraint and not ordinary CRuby behaviour, and CyberTrain builds its buffers with `+""` for it (cybertrain/cli/templates.rb:522). |
| 14 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. No matz/spinel commit was found whose test is `include?` with a polymorphic receiver and a polymorphic argument, and the element-by-element comparison that cites rule 14 is still in cybertrain/template/interpreter.rb. |
| 15 | Documented upstream: docs/FFI.md, read at the pin and at origin/HEAD, gives `ffi_buffer` as one static buffer that lives for the whole program, so threads sharing it race by design; CyberTrain still mallocs an out-parameter per call (db/sqlite_ffi.rb, storage/vips.rb). |
| 16 | **Not a Spinel item**: rule 16 records forms that work as in ordinary Ruby (spikes/NOTES.md). |
| 17 | **Fixed upstream** by matz/spinel#12630 (298116edff, test/class_read_before_header_raises.rb, the shape of rechecks/differing/class_before_definition.rb), which is in the pin; rule 17 never had a workaround and is Closed under AV. Run: rechecks/differing/class_before_definition.rb prints CRuby's result. |
| 18 | **Passes (run)**: rechecks/value_shapes.rb prints CRuby's output, and `@@hits` in a controller built with the framework answers what CRuby would. Fixed upstream by 7349e06dff (PR #6048, test/cvar_reopen_body.rb, the shape of rechecks/value_shapes.rb), which is in the pin; CyberTrain still keeps module-level ivars in place of `@@` variables (db/base.rb, config.rb, logger.rb and others). |
| 19 | **Passes (run)**: rechecks/io_shapes.rb prints CRuby's output. Fixed upstream by bdd828902a (issue #6158, test/io_poly_print_puts.rb: `puts` on an ivar holding `$stdout` or a StringIO), which is in the pin; CyberTrain's Logger still keeps `@io` StringIO-or-nil and writes to STDOUT on a separate branch (logger.rb). |
| 20 | **Passes (run)**: rechecks/socket_bare_readpartial.rb prints CRuby's output. Fixed upstream by 1e0dba06f4 (issue #4528, test/socket_readpartial_idle_thread_gc.rb, the shape of rechecks/socket_bare_readpartial.rb), which is in the pin; CyberTrain keeps `wait_readable` before each `readpartial` because its nil return is the idle timeout (cybertrain-hotwire's stream/websocket_server.rb, cybertrain/test/receiver.rb). |
| 21 | **Passes (run)**: rechecks/socket_shapes.rb prints CRuby's output. No Spinel commit with a test of a socket passed as a `Thread.new` argument and then waited on was found up to origin/HEAD, and CyberTrain still hands sockets to threads through method parameters (websocket.rb, telemetry.rb, cybertrain-hotwire's stream/poller.rb, cybertrain/test/receiver.rb). |
| 22 | Item L: documented upstream in docs/thread.md (da4485a580, in the pin and on origin/HEAD): a main that only joins counts among `SPINEL_WORKERS`, so such a program is given N+1, which is what Application.spinel_workers does. |
| 23 | Documented upstream: on the pin, spin's cmd_test (tools/spin.rb) writes `--regen` snapshots from a CRuby run and diffs the binary's merged stdout and stderr against them, as docs/spin.md says, so FFI tests take their snapshot from the binary through script/regen-snapshot. |
| 24 | Documented upstream: a call to a method the program never defines is refused at compile time (docs/limitations.md on the pin), so a test that does not require cybertrain/test cannot compile `test "..."`, and CyberTrain's tests require it themselves. |
| 25 | **Still there (run)**, by design: rechecks/2026.11.15.7033/r25_to_i.rb raises RangeError past 2**63-1. Item D, by design upstream: 412a2200c8, in the pin, makes String#to_i raise RangeError past 2**63-1, and Spinel's docs/int-overflow.md and docs/limitations.md document it; CyberTrain length-checks digits before `to_i` (e.g. HttpClient.content_length in cybertrain/http_client.rb). |
| 26 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. Fixed upstream: Spinel PR #7251 (a31952810a, in the pin) compiles `obj.attr += x` in blocks, procs and lambdas, with test/attr_op_write_value.rb as its test, so the rule is kept only as a writing rule that names no code. |
| 27 | **Fixed upstream**: Spinel PR #12629, in the pin, makes every socket read answer ASCII-8BIT and makes an append of socket bytes to non-ASCII UTF-8 text raise Encoding::CompatibilityError (test/socket_bytes_append_incompatible.rb), so AW is closed and framing by byte stays only as advice. Run: rechecks/differing/socket_bytes.rb prints CRuby's result. |
| 28 | **Passes (run)**: rechecks/io_shapes.rb prints CRuby's output. Fixed upstream: Spinel PR #5502 (a54fd58bb4, in the pin) makes URI.decode_www_form_component raise ArgumentError on a malformed escape, with test/uri_decode_bad_escape.rb as its test, and CyberTrain still refuses malformed escapes itself through spinel-http's Query.decode_valid (test/router.rb). |
| 29 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. No Spinel commit or test fixing this shape was found up to origin/HEAD, and the workaround stays in cybertrain/html.rb (`each_key`) and cybertrain-hotwire's cybertrain/stream.rb (`name_in?`). |
| 30 | **Passes (run)**: rechecks/dispatch_shapes.rb prints CRuby's output. No Spinel commit or test fixing this shape was found up to origin/HEAD, and Controller::DEFAULT_STATUS (cybertrain/controller.rb, test/controller_status.rb) stays. |
| 31 | **Passes (run)**: rechecks/dispatch_shapes.rb prints CRuby's output. No Spinel commit or test fixing this shape was found up to origin/HEAD, and the framework still calls `block.call(self)` in place of `yield self` (cybertrain/controller.rb). |
| 32 | **Passes (run)**: rechecks/rescue_shapes.rb prints CRuby's output. No Spinel commit or test fixing this shape was found up to origin/HEAD, and the framework still keeps its rescues in plain methods that take the block as a Proc (cybertrain/scheduler.rb, websocket.rb, http/json_body.rb). |
| 33 | **Fixed upstream**: Spinel a39414338a (refs #7797, test/json_error_hierarchy.rb) makes the JSON errors StandardErrors and is in the pin, yet cybertrain/http/json_body.rb still writes `rescue JSON::ParserError, StandardError`, so the rule is closed in spikes/NOTES.md while the clause is in the code. Run: `rescue StandardError` around `JSON.parse("{")` in a controller built with the framework rescues the error. |
| 34 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. No Spinel commit or test fixing this shape was found up to origin/HEAD, and the framework still gives each method name one return type (cybertrain/pagination.rb `row_offset`, cybertrain/html.rb `tag_attributes`, and others). |
| 35 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. No upstream commit with this shape's test was found, and CyberTrain keeps the mutation in Session#csrf_token! and the flash_payload methods (cybertrain/session.rb). |
| 36 | **Passes (run, 2026-12-23)**: a program that requires the whole framework and wires no middleware builds and runs. Never reduced; the test programs that require the framework still exercise every middleware they require. |
| 37 | A cost rule with no upstream commit found; Controller.status_code (cybertrain/controller.rb) still keeps the looked-up status in a typed local with `.to_i` on every branch, and the generated C was not read on the pin. |
| 38 | **Not a Spinel item**: ordinary Ruby visibility that CRuby also rejects; cybertrain/migration.rb keeps `assign_exec` public for `for_execute` and cites the rule. |
| 39 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. No upstream commit with this shape's test was found, and SafeString#+ in cybertrain/html.rb still builds its result in two steps. |
| 40 | **Passes (run)**: rechecks/dispatch_shapes.rb prints CRuby's output. Fixed upstream: Spinel cef493e200 (#4529, test/poly_call_user_call_arity_shadow.rb) fixes a user `call` of another arity shadowing Proc#call and is in the pin 2026.12.21.20494, but CyberTrain still names its entry points `helper_call` and `feature_middleware`. |
| 41 | **Passes (run)**: rechecks/type_shapes.rb section 41 prints CRuby's output. No Spinel commit or test with this shape was found, and CyberTrain keeps its whole-framework test programs and the check in script/check-reserved-names. |
| 42 | **Passes (run)**: rechecks/dispatch_shapes.rb prints CRuby's output. Fixed upstream by matz/spinel 1bb3b777b5 (PR #5197, test/proc_param_default_and_kwarg_escape.rb) and bf46f83b7e (PR #6104, test/proc_literal_through_poly_slot.rb), both in the pin; CyberTrain still hands lambdas over positionally or through a method (Gen::Routes.url_resolver). |
| 43 | **Passes (run)**: rechecks/type_shapes.rb prints CRuby's output. No Spinel commit with a test of this shape that came after 2026.09.12 was found (8ec905291d, test/attr_write_boxed_dispatch.rb, predates the observation), and generated models keep `attr_writer`, but for normalized, date and datetime columns, whose writers are `def`s (cybertrain/generator/models_emitter.rb, test/gen_models.rb). |
| 44 | **Passes (run)**: rechecks/rescue_shapes.rb section 44 prints CRuby's output. No Spinel commit with a test of rule 44's shapes was found, and CyberTrain still avoids `break` and `return` in DB.transaction blocks (cybertrain/db/pool.rb, cybertrain/db/sqlite/connection.rb). |
| 45 | **Passes (run)**: rechecks/rescue_shapes.rb prints CRuby's output. No Spinel commit fixing this C type error was found, and the framework still keeps rescuing transaction calls out of nested blocks (cybertrain/db/migrator.rb and the many rules 32/45 sites). |
| 46 | **Passes (run)**: rechecks/exception_shapes.rb and type_shapes.rb print CRuby's output, and endless recursion raises SystemStackError on the main thread and on another. No upstream fix found for the namespace and Hash-literal parts; small thread stacks are documented upstream in docs/thread.md (256 KB by default, `SPINEL_FIBER_STACK`), and CyberTrain keeps `MAX_RENDER_DEPTH = 12` and its Hash seeds. |
| 47, 53, 54 | **Passes (run)**: rechecks/2026.11.15.7033/r54_superclass.rb, rechecks/exception_shapes.rb and rescue_shapes.rb print CRuby's output. Item AE: no upstream commit or test was found that makes `superclass` answer for a package's exception class, so its upstream status is unknown. The full-name list ClientError::CLIENT_FAULTS and script/check-client-faults are still in place. |
| 48 | **Passes (run)**: rechecks/json_error_shapes.rb prints CRuby's output, and rechecks/differing/rescue_from_json_error.rb, built with the framework, prints its five lines. Fixed upstream: matz/spinel a39414338a (in the pin) makes JSON::ParserError a known exception class under JSON::JSONError < StandardError, and its test test/json_error_hierarchy.rb uses the constant as a value; the probe spikes/rechecks/json_error_shapes.rb holds the `rescue klass` and class-body `rescue_from(JSON::ParserError)` shapes, and the framework's Controller rescues StandardError and hands the error to `rescue_with_handler` (cybertrain/controller.rb), so nothing works around it. |
| 49 | **Passes (run)**: rechecks/2026.11.15.7033/r49_decode.rb prints CRuby's result and decodes in 1, 2 and 4 ms. Item AC: fixed upstream by matz/spinel#11786 (merge 173c9378f0, test/uri_decode_non_ascii.rb), an ancestor of the pin, and the byte-chunk decode in spinel-http's Query.decode is still in place. |
| 50 | **Passes (run)**: rechecks/rescue_shapes.rb prints CRuby's output. Fixed upstream: matz/spinel fb8ba1cc5a (#6552, in the pin) makes a yield-inlined method's locals written under a setjmp volatile, with test/setjmp_local_volatile.rb as its test (a local set in the begin and read in the ensure); the probe of rule 50's own shape is spikes/rechecks/rescue_shapes.rb, and the framework still uses a rescue and no ensure in its yielding transaction methods (cybertrain/db/sqlite/connection.rb, cybertrain/db/pool.rb). |
| 51 | **Passes (run)**: rechecks/container_shapes.rb prints CRuby's output. No matz/spinel commit or test names this shape, and it was never reduced from test/router.rb; the probe spikes/rechecks/container_shapes.rb holds a small form of both halves, and the framework still keeps one key type, Symbols, per program (cybertrain/model/bulk_writes.rb, test/router.rb, test/config_settings.rb). |
| 52 | **Passes (run)**: rechecks/2026.11.15.7033/r52_byteindex.rb, rechecks/differing/invalid_utf8.rb and rechecks/invalid_utf8_shapes.rb print CRuby's result. Items AD and AU: fixed upstream by matz/spinel#11787 (merge 84aa303b1a, test/string_byteindex_char_boundary.rb) for `byteindex`, and by #12625 (d8b2d3f378, test/strip_invalid_utf8_raises.rb) for `strip`, both in the pin. AU is closed ("Item register"); spinel-http still validates request text up front with Query.utf8! for AD. |
| 55 | **Passes (run)**: rechecks/container_shapes.rb prints CRuby's output. No matz/spinel commit can be named for this shape (e19bcf258b, in the pin, covers only Array elements reached through a parameter or a block); the probe spikes/rechecks/container_shapes.rb holds its three appends, and test/router.rb still does not assert an append through a Params reader. |
| 56 | Item 2: no Spinel commit was found that fixes the narrowing. Html.escape (cybertrain/html.rb) has no `case value when String` and takes `str = value.to_s`, and rule 56 is marked Closed for this item. |
| 57 | Item 7: not reduced and not retried on the pin; no upstream commit with a test of this shape was found in Spinel's Mutex and scheduler history, and CyberTrain keeps locks off the request path under rule 57 (cybertrain/template/helpers.rb Helpers.route_key). |
| 58, 65 | Item 1: no Spinel commit names the generated-new shape. Rule 65's argument-list shape is held by #8842 (test/path_call_args_rooted.rb, in the pin), and CyberTrain keeps SafeString.of and the locals of rules 58 and 65, both marked Permanent. |
| 59 | Item B: Spinel declares ffi_func functions under private asm-labelled names and makes an undeclared call a build error (#10255, 8dae0fd04f, test/reject/ffi_source_undeclared_call.rb), as docs/FFI.md documents; CyberTrain declares what it calls in cybertrain/db/sqlite_ffi.rb under rule 59. |
| 60 | **Passes (run)**: rechecks/value_shapes.rb prints CRuby's output. The interpolation half is fixed upstream by matz/spinel 8dfe4be8ce (#4634, in the pin; test/format_interp_binary.rb), but no commit could be named for the strlen copy into a loop's append buffer, whose probe is spikes/rechecks/value_shapes.rb; the framework still starts such locals as `+""` and fills them with `<<` (cybertrain/http/parameter_filter.rb, cybertrain-hotwire's cybertrain/stream/websocket_server.rb). |
| 61 | **Fixed upstream**: matz/spinel a39414338a (in the pin) gives JSON::NestingError its CRuby parents up to StandardError, and its test test/json_error_hierarchy.rb checks that chain; no rescue under cybertrain/ names JSON::NestingError, and rule 61 is closed ("Item register" and spikes/NOTES.md). |
| 62 | **Passes (run)**: rechecks/openssl_dispatch.rb prints CRuby's output. Fixed upstream: Spinel commit 7cdf4824d2 (refs #4816, test test/poly_string_builtin_under_user_name.rb) makes a String answer its own `getbyte` when a user class owns the name. It is an ancestor of the pin, and CyberTrain keeps its fresh `to_s` locals (cybertrain/router.rb, cybertrain/mailer.rb) and test/openssl_dispatch.rb. |
| 63 | **Passes (run)**: a small program of the shape the rule describes prints CRuby's result. No Spinel commit or test was found for locals of one name in sibling top-level blocks sharing a type (PR #12430's per-scope slots are the nearest change, and none of its tests has this shape). CyberTrain's test programs still name each block's locals apart (test/test_html.rb, test/assertions.rb). |
| 64 | **Fixed upstream**: Spinel commit da29fd2ccf (fixes #4864, test test/cvar_gc_root.rb) marks class variables as GC roots. It is an ancestor of the pin, and CyberTrain still keeps objects out of `@@` variables (cybertrain/logger.rb, cybertrain/test.rb, test/harness_gc.rb). |
| 66 | **Passes (run)**: a small program of the shape the rule describes prints CRuby's result. PR #8259 (commit 9d1db5c45b, test test/strbuf_accumulator_lent.rb) makes a helper's append through a parameter reach a String local that is also appended to directly, and it is an ancestor of the pin. No upstream fix was found for the `def name` half, and CyberTrain keeps TimeZone#zone_name and its buffer habits (cybertrain/time_zone.rb, cybertrain/test/http_receiver.rb). |
| 67 | **Passes (run)**: a small program of the shape the rule describes prints CRuby's result. Spinel's proc form for yielding methods on boxed receivers (65e078b748, test/poly_dispatch_yield_method.rb) was already in 2026.09.12, where this failed, and no later commit was found whose test is this item's shape. CyberTrain still calls the plain transaction methods on pooled connections (cybertrain/db/base.rb). |
| 68 | **Passes (run)**: a small program of the shape the rule describes prints CRuby's result. No Spinel commit or test was found for a Proc block reading an enclosing block's parameter two blocks deep. CyberTrain keeps DB.with yielding (cybertrain/db/pool.rb) and hoists such loops into methods (test/db_transaction_api.rb). |
| 69 | **Passes (run)**: rechecks/block_call_shapes.rb prints CRuby's output. No matz/spinel commit or test with the shape of rechecks/block_call_shapes.rb was found, and CyberTrain keeps the one-level form (DB.run_transaction in cybertrain/db/base.rb, Controller#run_action in cybertrain/controller.rb). |
| 70, 81, 89 | **Passes (run)**: for rules 81 and 89, rechecks/2026.11.15.7033/r81_rescue_relative.rb, r89_rescue_gone.rb and r89_rescue_missing.rb print CRuby's result, and a `rescue` arm naming an undefined constant raises NameError from the arm; rule 70's module alias, run on 2026-12-23 in test/db_transaction_api.rb with the whole framework, rescues. Item R: rule 89's shape is fixed upstream by matz/spinel#11650 (test/rescue_path_undefined_constant_raises.rb, with #11689 and #11690), an ancestor of the pin; no upstream commit or test was found for rule 81's same-name module shape or rule 70's module alias, and CyberTrain still spells rescued classes from the top and generates rescue arms only for defined classes. |
| 71 | No upstream change was found to how a narrowed return value is typed, and Cybertrain::Cast.hash and Cast.array (cybertrain/cast.rb) still copy into seeded containers. |
| 72 | **Passes (run)**: rechecks/outbound_socket_shapes.rb prints CRuby's output. Fixed upstream: matz/spinel commits with tests for Socket#bind/#connect with a sockaddr (#9762), IPSocket.getaddress (#9456), Socket::ResolutionError (#9539) and `connect_timeout:` (#11183) are all in the pin, while cybertrain/net/socket.rb keeps its destructuring and SO_ERROR forms. |
| 73 | **Passes (run)**: a small program of the shape the rule describes prints CRuby's result. No matz/spinel fix with a test was found for an ivar first assigned in a helper of `initialize`, and Config#initialize (cybertrain/config.rb) still assigns every ivar itself. |
| 74 | **Passes (run)**: a small program of the shape the rule describes prints CRuby's result. Fixed upstream: matz/spinel 7dd772b721 (PR #6970, test/const_lookup_ancestors_on_collision.rb) finds an inherited constant whose name another class also defines, and it is in the pin, while CyberTrain's test receivers still write `Receiver::MAX_LINE_BYTES`. |
| 75 | **Fixed upstream**: matz/spinel 28ddc0a761 (test/kernel_spawn_bare.rb) makes a receiverless `spawn` Process.spawn and is in the pin, and CyberTrain calls Process.spawn and Process.wait in cybertrain/main.rb and test/rate_limit_store.rb; rule 75 is closed ("Item register"). |
| 76 | **Not a Spinel item**: rule 76 matches CRuby. At the pin Spinel only warns at compile time about a constant it cannot resolve and raises NameError when the code runs (src/analyze_scope.c, src/codegen_expr.c), so code outside module Cybertrain keeps writing `Cybertrain::DB` (cybertrain/generator/association_emitter.rb, the DB aliases in test/). |
| 77 | Item H, Closed: **fixed upstream** by matz/spinel#10415 (a9b673aed5, test/block_forward_value_class.rb), an ancestor of the pin; test/db_with_value.rb uses DB.with's own value directly. |
| 78 | **Passes (run)**: rechecks/2026.11.15.7033/r78_puts_nil_io.rb and rechecks/nil_only_puts_openssl.rb print CRuby's result. Item K: fixed upstream by matz/spinel#11129 (8ec94a54ee, test/poly_io_puts_print_string_local.rb), which is in the pin; Logger#write_now still writes with `@io.write` under rule 78. |
| 79 | **Fixed upstream** by matz/spinel#11137 (805a3585, test/yield_block_raises_str_store.rb, which holds the rule's program), an ancestor of the pin; CyberTrain writes the shape plainly in test/console.rb and the rule is closed. Run: rechecks/2026.11.15.7033/r79_raise_block.rb prints CRuby's result. |
| 80 | Items AB and BB. **Still there (run)** for `blocking: true` and for no option: rechecks/2026.11.15.7033/r80_ffi_blocking.rb and r80_ffi_none.rb print `ticks=1` at `SPINEL_WORKERS=1` in three runs of three and `ticks=10` at 2; r80_ffi_offload.rb prints `ticks=10` at both. Upstream documents this in docs/FFI.md and offers `offload: true`, which CyberTrain's waiting SQLite calls use. Socket.getaddrinfo runs on an offload thread in the pin (matz/spinel#12712), and, run, other threads ran through a 1.5 s lookup at `SPINEL_WORKERS=1`. With the framework built on 2026.12.21.20492, an aggregate, `CREATE TABLE ... AS` and `VACUUM INTO` left other threads running at `SPINEL_WORKERS=1`, and a read whose later rows are slow stopped them: a read's steps after the first are plain calls. BB's wake-byte fix, #12929 (test/ffi_offload_wake_byte.rb), is in the pin, and its program passes (run), so the offloaded SQLite waits have it under them. |
| 82 | **Passes (run)**: rechecks/2026.11.15.7033/r82_module_ivar_lambda.rb prints CRuby's result. Item Y: fixed upstream by matz/spinel#11800, whose test (test/class_body_ivar_lambda_param.rb) is Y's program, and carried by the pin; the framework still makes its stored lambdas in methods. |
| 83 | Item M: **fixed upstream** by matz/spinel#11193 (820b9a6a6e, packages/pty/test/pty_stdout_written_through.rb), which is in the pin; Console.run still flushes after its banner and every prompt under rule 83. |
| 84 | Documented upstream: at the pin a call to a class method that no class in the program defines is refused at compile time as CR_NOMETHOD (src/codegen_util.c, test/collect/refusals.expected), so a program must require every file whose class methods it names, and script/preview-e2e step 10 checks for that refusal. |
| 85 | **Not a Spinel item**: rule 85 records a form that works; CyberTrain waits with Queue#pop(timeout:) (cybertrain-hotwire's cybertrain/stream/hub.rb `stream_pop`), and the pin's own tests exercise the call (test/queue_*.rb). |
| 86 | **Passes (run)**: r86_date_range.rb, r86_range_boxed.rb and r86_range_direct.rb of rechecks/2026.11.15.7033/, and rechecks/float_range_boxed.rb and container_shapes.rb, print CRuby's result. Item Q: fixed upstream by matz/spinel#10998 (Time and Date ends, test/time_range.rb) and #11639 (boxed Float Range, test/range_boxed_any_ends_is_range.rb), both ancestors of the pin; closed on 2026-12-27: `where` (cybertrain/relation.rb) and the validator options (cybertrain/validator.rb) take a Range of any ends. |
| 87 | **Not a Spinel item**: rule 87 records a form that works; CyberTrain adds class methods to Time and Date from Ruby source (cybertrain/time_ext.rb, cybertrain/clock.rb), and nothing is asked of Spinel. |
| 88 | **Passes (run)**: rechecks/2026.11.15.7033/r88_stored_block_override.rb prints CRuby's result. Item Z: no upstream commit with Z's program as its test was found; the framework still keeps block-only methods off its base classes (rule 88, narrowed by rule 111). |
| 90 | **Passes (run)**: rechecks/2026.11.15.7033/r90_yield_arg.rb prints CRuby's result. Item S: fixed upstream by matz/spinel#11643 (test/yield_argument_runs_block_once.rb, the `C.str(yield)` shape), an ancestor of the pin; cybertrain/cache.rb's fetch family still assigns `computed = yield` before the cast. |
| 91 | **Passes (run)**: rechecks/2026.11.15.7033/r91_exit_thread.rb prints CRuby's result. Item T: fixed upstream by matz/spinel#10978 (2bad8cbc76, test/thread_exit_raises_in_main.rb), an ancestor of the pin; the feed supervisor still signals through `Background.feeds_failed?` and the feeds role's main thread returns the status. |
| 92 | **Split (run)**, as on 2026.11.15.7033: rechecks/2026.11.15.7033/r92_concern_keeps_block.rb, which keeps its `included` block, is refused, and r92_concern_refusal.rb, which drops it, builds. No upstream fix found: matz/spinel#11683 (c35b0d2426, an ancestor of the pin) leaves out a block handed to a method that never uses its block, but its test (test/def_in_block_never_run.rb) checks defs, not the rule's refused call, and nothing upstream speaks to a kept block; CyberTrain keeps its no-op stubs (cybertrain/active_support.rb) and the blanked concern copies (cybertrain/generator/concerns_emitter.rb). |
| 93 | **Passes (run)**: rechecks/2026.11.15.7033/r93_def_in_block.rb prints CRuby's result. Item U: fixed upstream by matz/spinel#11683 (test/def_in_block_never_run.rb, rule 93's program), an ancestor of the pin; gen still writes a concern's `class_methods` as `def self.x` plus a forwarder from a copy whose block is blank (cybertrain/generator/concerns_emitter.rb). |
| 94 | Item X: **passes (run, 2026-12-23)**, no workaround: Runner.run in cybertrain/generator/runner.rb hands both scans of app/controllers to both emitters, and examples/blog's bin/gen.rb converges. |
| 95 | **Not a Spinel item**: Spinel's docs/limitations.md and test/binding_lvget.rb (062e5c3cf5, an ancestor of the pin) support `binding.local_variable_get` with a literal name such as `:if`, and CyberTrain uses that form in cybertrain/rate_limit.rb and cybertrain/generator/routes_dsl.rb. |
| 96 | Item V: **passes (run, 2026-12-23)** with the plain call put back; the workaround stays: `Strftime.walk` is what `time_tag_strftime` and `I18n.l` call. |
| 97 | Item W: the pin carries matz/spinel#11801 and #11860, and the test of #11801 (test/proc_reader_reach_skips_unrelated_appender.rb) is W's call shape; W itself was never reduced and the blog was not rebuilt without the copy, so Component still passes `"#{@name}"`. |
| 98 | Documented upstream: spin on origin/HEAD and on the pin refuses to compile a C file that Spinel wrote inside a package tree and prints a warning (tools/spin.rb:616, aad659e64e, #4362, tested in tools/spin_e2e.sh), so probe output still has to be written outside the package. |
| 99 | **Not a Spinel item**: a shallow `dup` is ordinary Ruby, and CyberTrain's own Relation#dup in cybertrain/relation/typed.rb, tested by test/relation_dup.rb, is still in place. |
| 100 | **Passes (run)**: rechecks/2026.11.15.7033/r100_float_round.rb prints CRuby's result. Item AF: fixed upstream by matz/spinel#11770 (merge 8cceb08f6e, test/float_round_n_boxed_tie.rb), an ancestor of the pin, and Cast.round_digits still rounds on the digits of Float#to_s. |
| 101 | Item AI. **Passes (run)**, compile time only: spikes/phase4b/locale_hash.rb compiles in 3.1 s and locale_hash_split.rb in 6.6 s, so the split costs time there; not measured in an application. PR #14760, in the pin, builds a large typed literal from static tables when its String leaves are frozen literals. CyberTrain keeps writing locale tables as fill methods. |
| 102 | **Not a Spinel item**: I18n still keeps the locale as a thread-local Symbol in `Thread.current[:cybertrain_i18n_locale]` (cybertrain/i18n.rb), the form spikes/phase4b/thread_locale.rb records; it has not been re-run on the pin. |
| 103 | **Not a Spinel item**: the forms rule 103 records (stored resolver lambdas in I18n.install_dictionary, and `with_locale` yielding into a local and restoring in `ensure`) are still in cybertrain/i18n.rb and cybertrain/generator/locales_emitter.rb; spikes/phase4b/dictionary_lambda.rb has not been re-run on the pin. |
| 104 | **Passes (run)**: rechecks/2026.11.15.7033/r104_builtin_superclass.rb and r104_builtin_variants.rb, and rechecks/builtin_superclass_no_module.rb and builtin_superclass_with_module.rb, print CRuby's result. Item AJ: fixed upstream by PR #11443 (7d36f11960, test/class_of_builtin_value_ancestry.rb), which is in the pin; CyberTrain still keeps the BUILTIN_PARENTS table in cybertrain/exception_lineage.rb. |
| 105 | Documented upstream: Spinel's docs/limitations.md documents refusing a provably undefined call at build time (20a06d01c9, in the pin). That `1.month` instead compiles to a run-time NoMethodError once some class defines `month` rests on CyberTrain's spikes/phase5/durations_month.rb and spikes/phase5/durations_month.rb, neither re-run on the pin. |
| 106 | **Not a Spinel item**: cybertrain/zoned_time.rb defines the Time reader names (`day`, `hour`, `min`, `wday`, `zone`) on ZonedTime, as spikes/phase5/durations.rb showed is safe; not re-run on the pin. |
| 107 | Item AM: documented as a limitation in Spinel's docs/limitations.md: a release build answers only the raise point's frame (0bfa57e3a2, in the pin) and `--debug` gives the full backtrace. **Run**, from a small program, not spikes/phase5/backtrace.rb: a release build keeps the frame that raised (`file:line:in 'Class#method'`, a `Hash#fetch` error's included) and has none for a builtin's own error such as `nil.foo` (design.md D163). CyberTrain still names a failing test by its `test` line. |
| 108 | **Passes (run)**: item AL, fixed by matz/spinel#18235. CyberTrain still checks the binary's freshness itself (ToolBinary.fresh?). |
| 109 | **Passes (run)**: spikes/phase5/nil_default_time.rb prints CRuby's result. Item AN: fixed upstream by PR #11447 (5e4acba267, test/nil_default_time_param.rb), which is in the pin; the NO_EXPIRES default in spinel-http and the Cast.time_or_nil calls in cybertrain/cookie_jar.rb stay. |
| 110 | **Passes (run)**: spikes/phase5/case_nullable_temp.rb compiles and prints CRuby's result. Item AO: fixed upstream by matz/spinel#12334 (5f9e81dfc, test/case_nilable_subject_next_method.rb), which is in the pin; rule 110's `if` chains stay in the framework. |
| 111 | **Not a Spinel item**: the feature registry in cybertrain/feature.rb is the shape spikes/phase6/feature_registry.rb exercised, and rule88_order.rb narrows item Z to a block written in a class body before the override's `def`; not re-run on the pin. |
| 112 | Item AT: **fixed upstream** by matz/spinel#12626 (test/file_instance_stat_reads_descriptor.rb), which is in the pin; CLI::BuildLock#same_file? takes `f.stat` with no IO.for_fd, and rule 112 is closed. Run: spikes/phase5/flock_fstat.rb prints CRuby's result. |
| 113 | **Not a Spinel item**: Cybertrain.error.handle in cybertrain/error_reporter.rb is the one-rescue yielder rule 113 describes, and test/error_reporter.rb covers it through a forwarding block, with `next` and nested in blocks; not re-run on the pin. |
| 114 | **Passes (run)**: `sleep 0` lets another thread run at `SPINEL_WORKERS=1` (matz/spinel#18223). Closed; test/logger_scope.rb still meets through Queues and test/logger_threads.rb sleeps 2 ms. |
| 115 | A measurement, not a defect: Logger's lock held for the one write cost nothing measurable in spikes/phase5/logger_lock/run.sh, and cybertrain/logger.rb keeps that lock around the write alone; not re-measured on the pin. |
| 116 | **Passes (run)**: spikes/phase5/stringio_threads.rb prints CRuby's result in six runs of six. Item AQ: fixed upstream by matz/spinel#12783 (a4a7c6c52, packages/stringio/test/stringio_threads_write.rb), which is in the pin; Logger::LOCK stays in cybertrain/logger.rb. |
| 117 | **Passes (run)**: spikes/phase5/queue_in_array.rb prints CRuby's result. Item AP: no upstream test of a Queue taken from an Array of Queues was found (matz/spinel#11747 tests only a mixed Array's element); rule 117's workaround in test/logger_scope.rb stays. |
| 118 | **Not a Spinel item**: test/error_reporter.rb pushes exactly one release token per expected delivery, clears its Queues between phases and waits on `STARTED.pop(timeout: 5)`; this is how a thread test is written. |
| 119 | **Not a Spinel item**: cybertrain/logger.rb freezes NO_SCOPE's tags and context and test/logger_scope.rb asserts that writes to them raise FrozenError; nothing is asked of Spinel. |
| 120 | Documented upstream: spin test at the pin and at origin/HEAD reuses a test binary whose mtime is newer than every input (tools/spin.rb cmd_test, #3202), as docs/internals/spin.md section 5 documents, so a binary compiled from sources read before an edit is still reused. |
| 121 | **Not a Spinel item**: test/framework_names_compiles.rb compiles a nullable String reader beside a String framework method of the same name, and cybertrain/ident.rb with cybertrain/generator/model_validation.rb accept exactly that pairing; nothing is asked of Spinel. |
| 122 | **Passes (run)**: rechecks/differing/require_in_regex.rb prints CRuby's result; it stays in differing/. Item AR: in the pin requires come from the parse tree's call nodes only (`sp_load_call`, src/spinel_parse.c), and no upstream test holds a require inside a regex literal; test/gen_jobs.rb's split keyword stays. |
| 123 | **Passes (run)**: rechecks/differing/env_nonliteral_key.rb, built with the framework, prints `set: 0.0.0.0`; it stays in differing/. Item AS: the side channel the item's generated C showed (`sp_strbuf_read_pub` setting `_sp_ret_strbuf`) is removed upstream by d509dadcc2 (matz/spinel#12115), which is in the pin, and no test covers the shape; nothing in CyberTrain works around it. |
| 124 | Item AY: **fixed upstream** by matz/spinel#12628 (ac8834fd8a, test/yield_block_const_void_call_poly_slot.rb, the item's program), in the pin, and the typed values are gone from cybertrain/console.rb; AY is closed ("Item register"). Run: rechecks/differing/raising_helper_beside_lambda.rb prints CRuby's result. |
| 125 | **Passes (run)**: its programs stay near 4 MB of peak RSS, the `clone` shape included. Item AZ: all three halves have upstream fixes in the pin: matz/spinel#12115 for Symbol#to_s, #12166 for `.freeze`, and #12784 for `clone`, the only one with a test (test/string_clone_frozen_collected.rb); the Cybertrain::Key.string_of workaround is still in place. |
| 126 | Item F: **fixed upstream** by matz/spinel#10260 (c624e3632b, test/nil_call_argument_keeps_side_effects.rb), an ancestor of the pin, and nothing in CyberTrain cites rule 126, though that rule's last line is not set to "Closed"; F is closed ("Item register"). |
| 127 | Item BC: fixed upstream after 2026.12.07.16714 (run on master, 2026-12-23); the workaround stays: test/polymorphic.rb leaves the generator check to test/polymorphic_gen.rb. |
| 128 | **Passes (run)**: item BF, closed (matz/spinel#18206, #18614). |
| 129 | **Passes (run)**: item BG, closed (matz/spinel#18149). |
| 130 | **Passes (run)**: item BJ, closed (matz/spinel#18551). |
| 131 | **Passes (run)**: item BK, closed (matz/spinel#18585). |
| 132 | Item BL: the text of a `warn` is mapped (matz/spinel#18730); the load path and the computed requires are not, and `cybertrain build --static` rewrites them. |
| 133 | **Passes (run)**: item BN, closed (matz/spinel#21763 and #21764). |
| 134 | **Passes (run)**: item BO, closed. |
| 135 | **Passes (run)**: item BP, closed (matz/spinel#19805). |
| 136 | **Passes (run)**: item BQ, closed. |
| 137 | **Passes (run)**: item BR, closed. |
| 138 | **Passes (run)**: item BS, closed (matz/spinel#21761). |
| 139 | **Passes (run)**: item BT, closed (matz/spinel#21765). |
| 141 | **Passes (run)**: item BV, closed. |
| 145 | **Passes (run)**: item BW, closed (matz/spinel#21762). |
| 146 | **Passes (run)**: item BX, closed. |
| 147 | **Passes (run)**: item BY, closed (matz/spinel#21766). |

### Run on 2026-12-22

What was run, as the top of this document says: on Linux x86_64 (gcc
13.3.0, `-O 0`) beside CRuby 3.3.6, with 2026.12.21.20492 (f649a55076) and
with matz/spinel master e4afaf5d4, which gave the same result for every
program both built. Rows marked "framework" were built with
2026.12.21.20492 only, with the framework at 2a57d20 or later. No earlier
pin was built as a control. The table above, "Item register" and the
items' sections say what each result means for its rule or item.

| Rule or item | Run on 2026-12-22 |
| --- | --- |
| rechecks/run.sh's programs | **Passes (run)**: every `.rb` file of rechecks/ prints CRuby's output. |
| 49, 52, 54, 78, 79, 81, 82, 86, 88, 89, 90, 91, 93, 100, 104 | **Passes (run)**: the programs of rechecks/2026.11.15.7033/ print CRuby's result (49 decodes in 1, 2 and 4 ms). |
| 109, 110, 112, 116, 117 | **Passes (run)**: spikes/phase5/nil_default_time.rb, case_nullable_temp.rb, flock_fstat.rb, stringio_threads.rb (six runs of six) and queue_in_array.rb print CRuby's result. |
| 17, 27, 52, 122, 124 | **Passes (run)**: rechecks/differing/class_before_definition.rb, socket_bytes.rb, invalid_utf8.rb, require_in_regex.rb and raising_helper_beside_lambda.rb print CRuby's result. They stay in differing/. |
| 48, 123 (framework) | **Passes (run)**: rechecks/differing/rescue_from_json_error.rb prints its five lines, and env_nonliteral_key.rb prints `set: 0.0.0.0`. |
| 63, 66, 67, 68, 73, 74 | **Passes (run)**, from a small program of the shape each rule describes. |
| 2 | **Changed (run)**: rechecks/2026.11.15.7033/r02_instance_exec_stored.rb compiles and prints `7`, but an instance variable in the block reads nil (BE). |
| 25 | **Still there (run)**, by design: `to_i` past 2**63-1 raises RangeError. |
| 80 | **Still there (run)** for `blocking: true` and for no option: `ticks=1` at `SPINEL_WORKERS=1` in three runs of three, `ticks=10` at 2. `offload: true` prints `ticks=10` at both. |
| 92 | **Split (run)**, as on 2026.11.15.7033: the program that keeps its `included` block is refused, the one that drops it builds. |
| 101 | Compile time only: spikes/phase4b/locale_hash.rb 3.1 s, locale_hash_split.rb 6.6 s. |
| 107 | **Changed (run)**: a release build keeps the frame that raised, and has none for a builtin's own error such as `nil.foo`; `Hash#fetch`'s error has one. From a small program, not spikes/phase5/backtrace.rb. |
| N, O, P, AG, AZ, BB | **Passes (run)**: see their rows in "Item register". |
| AX | **Still there (run)**: rechecks/differing/json_parse_nesting.rb. |
| BD | **Still there (run)**: rechecks/2026.12.14.16721/bd_offload_idle_count.rb prints `bad=2/150` (e4afaf5d4: `bad=2/210`). |
| BE | **Still there (run)**: rechecks/2026.12.21.20492/be_instance_exec_ivar.rb prints `ivar: nil`. |
| 128 (BF) | **Still there (run)**, on the pin, 2026.12.21.20494, only: rechecks/differing/super_into_extended_method.rb. |
| `fork`, a stack overflow | Not rules: `fork` with `Process.wait` works, also with a second thread running; endless recursion raises SystemStackError on the main thread and on another (rule 46). |
| `rescue` of an undefined constant | NameError from the arm, as under CRuby (rules 81 and 89). |
| computed `send`, `respond_to?`, `instance_variable_get`, `const_get`, `method_missing` | Match CRuby in small programs (rule 1, a policy, stands). `define_method` with a computed name in an instance method is refused; there is no `eval` and no `ripper`. |
| SQLite calls (framework) | At `SPINEL_WORKERS=1` an aggregate, `CREATE TABLE ... AS` and `VACUUM INTO` left other threads running; a read whose later rows are slow stopped them (rule 80). |
| Rules the AGENTS.md that `cybertrain new` writes does not carry (framework) | A controller with a method answering nil, a String or an Integer, a local starting as nil, unseeded `[]` and `{}`, `k, v = split`, `@@hits` and `rescue StandardError` around `JSON.parse("{")` compiles and answers what CRuby would. |
| Rules 11, 15, 36, 37, 64, 70, 71, 83 (under a pty), 94, 96, 97, 127; items 5 (a), 6, 7, E, AA, AH, AK, AL, BA (under AddressSanitizer), BC | Not run. Nothing was run on macOS. |

### Run on 2026-12-23

On Linux x86_64 (gcc 13.3.0, `-O 0`), beside CRuby 3.3.6, with two builds
of matz/spinel master that carry the fixes of saeki-mototsune/spinel#27:
ba6f1402b ("A") and 16360dc5d ("B"). A pass says what upstream does with those fixes in, not
what the pin does: the pin was not run, and no workaround can go on the
strength of this table.

| Rule or item | Build | Run on 2026-12-23 |
| --- | --- | --- |
| BE, BF, BG | A | **Fixed by the patch**: be_instance_exec_ivar.rb, super_into_extended_method.rb and bg_empty_hash_default.rb print CRuby's result, and the last one's inference settles. Without the patch all three still fail on ba6f1402b. |
| 108 (AL) | B | **Fixed by the patch**: `spin build` leaves the binary alone after a change to a file it does not load, and rebuilds after one to a file it loads (tools/spin_e2e.sh, `testedit`). |
| 114 | B | **Fixed by the patch**: `sleep 0` lets another thread run at `SPINEL_WORKERS=1` (test/sleep_zero_yields_turn.rb in Spinel). |
| BD | B | **Passes**: bd_offload_idle_count.rb prints `bad=0` in three runs of three (matz/spinel#17177). |
| 127 (BC) | B | **Passes**: test/polymorphic.rb of commit 8719400b builds in 38 s and prints its snapshot. ba6f1402b without the patch compiles it to C in 29 s. |
| AX | B | json_parse_nesting.rb still differs from CRuby 3.3.6 (json 2.7.2) and agrees with json 2.18.0. |
| 96 (V) | A | **Passes** (framework): `Strftime.walk_fields` cut down to `time.strftime(pattern)` formats a Time and a Date. |
| 70 (R) | A | **Passes** (framework): test/db_transaction_api.rb with `rescue DB::Error` in place of the full name prints its snapshot. |
| 36 | A | **Passes** (framework): a program that requires `cybertrain` and wires no middleware builds and runs. |
| 94 (X) | A | **Passes**: examples/blog's bin/gen.rb compiles to C with no convergence warning. |
| 57 (7) | A | Not reproduced by a probe of 32 threads on one Mutex (no wait over 20 ms at 1, 2 and 4 workers). The benchmark that stalled was not run. |

### Run on 2026-12-26

On Linux x86_64 (gcc 13.3.0, `-O 0`), beside CRuby 3.3.6, with
2026.12.26.20500 (7750ca93d3), the pin then. Nothing was run on macOS.

| Rule or item | Run on 2026-12-26 |
| --- | --- |
| BE, 128 (BF), 129 (BG), 130 (BJ), 131 (BK) | **Passes (run)**: be_instance_exec_ivar.rb, super_into_extended_method.rb, bg_empty_hash_default.rb (with no convergence warning), bj_file_p_on_fifo.rb and bk_gsub_hash_binary.rb print CRuby's result. |
| BI | **Passes (run)**: bi_undefined_class_in_hash_literal.rb compiles, and raises `uninitialized constant Missing (NameError)`. |
| BD | **Passes (run)**: bd_offload_idle_count.rb prints `bad=0/30` in three runs of three. |
| 132 (BL) | Half fixed: bl_prefix_map_gaps.rb prints its `warn` text mapped, and `strings` still finds the directory in the load path and the paths of a computed require. |
| 114 | **Passes (run)**: four threads that call `sleep 0` between storing and reading a value see each other's at `SPINEL_WORKERS=1`. |
| 108 (AL) | **Passes (run)**: `spin build` leaves a binary alone after a change to a `.rb` file it does not load. |

### Run on 2027-01-02

On Linux x86_64 (gcc 13.3.0, `-O 0`), beside CRuby 3.3.6, with matz/spinel
master b700c9d43 (2027-01-02), which the pin @@TAG@@ carries. Nothing was run
on macOS.

| Rule or item | Run on 2027-01-02 |
| --- | --- |
| 133 to 139, 141 and 145 to 147 (BN to BT, BV to BY) | **Passes (run)**: the twelve programs of spikes/rechecks/2026.12.26.20500/ print CRuby's result. |

## What CyberTrain still works around

The pin when this was written was 2026.12.21.20494. Every row below was read in the
matz/spinel checkout at a67486ba6e (2026-12-22): each commit, test and
document a row names is in the pin. A row that says "run" gives what the
item's program did in the run of 2026-12-22 (the top of this document).

| Workaround | Item | On 2026.12.21.20494 |
| --- | --- | --- |
| `extern` declarations in the `ffi_source` of cybertrain/db/sqlite_ffi.rb (rule 59) | B | An undeclared call in an `ffi_source` is a build error (#10255, test/reject/ffi_source_undeclared_call.rb), and Spinel's docs/FFI.md documents it; the declarations stay |
| `HttpClient.content_length` checks the digits before `to_i` (cybertrain/http_client.rb, rule 25) | D | By design (run: rechecks/2026.11.15.7033/r25_to_i.rb raises RangeError): `String#to_i` raises `RangeError` past 2**63-1 (412a2200c8), and docs/int-overflow.md and docs/limitations.md document it; kept |
| `SafeString.of` and binding arguments to locals (rules 58 and 65) | 1 | No Spinel commit names the generated-new shape; #8842 (test/path_call_args_rooted.rb) holds rule 65's argument-list shape; both rules are marked Permanent and stay |
| `Logger#write_now` writes with `@io.write` instead of `@io.puts` (cybertrain/logger.rb, rule 78) | K | Passes (run): rechecks/2026.11.15.7033/r78_puts_nil_io.rb and rechecks/nil_only_puts_openssl.rb print CRuby's result; fixed upstream by #11129 (test/poly_io_puts_print_string_local.rb); the workaround is still in place |
| The `server`, `worker` and `feeds` roles set `SPINEL_WORKERS` to `workers + 1` when `workers > 1` (`Application.spinel_workers_for`, cybertrain/application.rb; cybertrain/roles/*.rb) | L | Documented upstream in docs/thread.md (da4485a580): a main that only joins counts among `SPINEL_WORKERS`, so such a program is given `N+1`; this is how Spinel is used, not a debt |
| `Console.run` flushes after the banner and after every prompt (cybertrain/console.rb, rule 83) | M | Fixed upstream by #11193 (packages/pty/test/pty_stdout_written_through.rb); the workaround is still in place |
| `Net::TcpStream` connects with `connect_nonblock` + `wait_writable` + `SO_ERROR` (cybertrain/net/socket.rb, rule 72), not `TCPSocket.new(connect_timeout:)`; the connect form also serves the per-request deadline | O | Passes (run): `connect_timeout:` raises IO::TimeoutError when the time is up; fixed upstream by #11183 (test/tcp_socket_connect_timeout_unanswered.rb); the connect form stays for the deadline |
| `HttpClient` does the TLS handshake and every read itself, with bounded waits (D24) | P | Passes (run): a silent TLS peer ends in the timeout set, and other threads run meanwhile; fixed upstream by #11095 (packages/net/test/net_https_open_timeout.rb); `HttpClient` stays for its deadline and its address policy |

Two workarounds are gone. The refusal under C is fixed upstream (#10525,
#10524), and test/template_engine.rb builds its Hash the plain way. H is
fixed upstream (#10415), and test/db_with_value.rb uses the block's own
value. Both items keep their rows in "Item register".

## Accepted as Spinel constraints

The workarounds for B, D and 1 are how CyberTrain is
written for Spinel, not debts to pay off. They are not targets for future
fixes, in CyberTrain or upstream: do not try to remove them, do not open
upstream issues or pull requests for them, and do not re-check them on
each new Spinel release. Revisit one only if Spinel itself changes the
behaviour behind it (its release notes or docs say so).

Each status below was read in the Spinel sources at the pin
(2026.12.21.20494) and in the CyberTrain code. Of their programs only D's
was run on 2026-12-22 (the top of this document), and it raises
RangeError as documented.

- **B, `extern` declarations in `ffi_source`.** Spinel's documented rule
  (docs/FFI.md): a fragment declares what it calls. An `ffi_source` call to
  a function nothing declares is a build error (matz/spinel#10255,
  `test/reject/ffi_source_undeclared_call.rb`, in the pin). The declarations
  are in `cybertrain/db/sqlite_ffi.rb` (rule 59, Permanent).
- **D, `HttpClient.content_length` refusing more than 18 digits.** The
  `RangeError` is the default `raise` mode's intended behaviour (Matz,
  412a2200c, in the pin), and Spinel's `docs/int-overflow.md` and
  `docs/limitations.md` document it. The digit-length checks before `to_i`
  are under rule 25 (Permanent), for example in `cybertrain/http_client.rb`.
- **1, `SafeString.of` and binding a String to a local before `new`.** No
  reduced program of this shape exists, so there is nothing to send
  upstream, and no Spinel commit names it. `SafeString.of` is in
  `cybertrain/html.rb`; new code keeps following rule 58 (Permanent).

## Correctness

### 1. A generated `new` can free its own arguments (use-after-free)

Status: upstream unknown, not reduced; read on the pin 2026.12.21.20494,
nothing compiled. No Spinel commit names the generated-`new` shape. The nearest tests hold
neighbouring shapes: matz/spinel#8842 (817113f1e3,
test/path_call_args_rooted.rb) holds an argument that builds a new value
while a later one allocates, which is rule 65's `File.join` shape;
#8871 (148499714b, test/class_value_new_defaults_rooted.rb) holds the
defaults a class-value constructor arm passes. Both are in the pin. Neither
is this item's program. CyberTrain keeps `SafeString.of` and the locals of
rules 58 and 65, which spikes/NOTES.md marks Permanent.

`Foo.new(<a String made in the argument>)` allocates the object first, which
may run a collection, and roots its arguments only after that. A String
that only the argument holds (an interpolation, `code.strip`, a `+""` buffer
converted to a String) can be swept; the object keeps a dangling pointer and
a later read crashes.

- Seen on 2026.09.12 as a SIGSEGV in 4 to 17% of the benchmark's seeding
  runs; located with an AddressSanitizer build (`spinel app.rb --cc=<wrapper running cc
  -fsanitize=address -fno-sanitize-address-use-after-scope -g>`,
  `ASAN_OPTIONS=fast_unwind_on_malloc=0`). Changing allocation counts moves
  the window, so unrelated commits looked like fixes.
- The shape the benchmark crashed on was never reduced. The two small
  shapes tried, `Foo.new("v#{i}".strip)` and `Foo.new("x#{i}" + "y")`, never
  showed the bug: on 2026.09.12 the generated C already rooted each
  argument at the call site before `sp_Foo_new`. A check of the general case has to build the program
  and the runtime with the same AddressSanitizer setting
  (docs/performance-next.md, "Memory errors") and run with
  `SPINEL_GC_SLAB=0`, since the object slab hides a freed object from the
  sanitizer.
- Today: bind the String to a local first, or pass it through an ordinary
  method (`SafeString.of`), whose parameters are rooted on entry (rule 58).
- Asked of Spinel: root the arguments of the generated `new` before it
  allocates.

### 2. A parameter used only through `to_s` is narrowed to one caller's type

Status: closed ("Item register"); upstream unknown, not reduced; read on
the pin, nothing compiled. No Spinel commit fixing the narrowing was
found. The workaround is gone from the framework:
`Html.escape` (cybertrain/html.rb) takes `str = value.to_s` with no
`case value when String`, and spikes/NOTES.md marks rule 56 Closed for this
item. The callers' `x.to_s` stays for speed.

`Html.escape(value)` was typed as taking an Integer because one caller
passed one; Strings passed by other callers came out as `"0"`. A parameter
of a caller that is otherwise unused is typed as an Integer the same way.

- Seen in the router tests (wrong output, no error). A two-caller program
  (`esc(1)`, `esc("abc")`) does not show it; it takes the router tests'
  shapes.
- Asked of Spinel: unify the types of every call site, or widen to untyped
  instead of picking one.

### 3. An Array assigned to a local of a wider element type is copied

Status: fixed upstream by matz/spinel#10257 (test/array_conditional_alias_widening.rb,
whose ternary case is the program below) and, for a `case` of 17 or more
arms, #10417 (003ceda5d3); `OpenSSL::Digest#to_s` is typed by #10256. All are
ancestors of the pin 2026.12.21.20494 (read, nothing compiled). CyberTrain
never had a workaround, and the item is closed ("Item register").

When pushes through a local make its element type wider than the Array
assigned to it, the assignment converts: `sp_PolyArray_from_int_array(...)`
makes a new Array, and every later `<<` goes to the copy. Ruby code that
picks one of two Arrays and appends to it loses the appends, silently.

```ruby
def pick(x) = x
pick("s")              # pick returns an untyped value
def f(gap)
  head = Array.new(0) { 0 }
  tail = Array.new(0) { 0 }
  tail << 1
  groups = gap ? tail : head
  groups << pick(2)    # a boxed value: groups becomes a PolyArray copy
  tail.size
end
puts f(true)           # CRuby prints 2; a build with the bug prints 1
```

- Seen in test/http_client.rb: `::ffff:127.0.0.1` was classified as
  "reserved" instead of "loopback", because `IpAddress.parse_ipv6`'s
  dotted-IPv4 tail went into the copy. It surfaced only there because the
  openssl package's `OpenSSL::Digest#to_s` returned an untyped value, which
  left the result of every `x.to_s` on a boxed receiver untyped and the
  bytes pushed into `groups` boxed.

### Two shapes master 9b9972399 got wrong

Found in review on matz/spinel master 9b9972399 (2026-10-28). Status:
fixed upstream by matz/spinel#10416 (923382ed1f, the chain of locals) and
#10417 (003ceda5d3, the `case` of 17 or more arms), both ancestors of the
pin 2026.12.21.20494 (read, nothing compiled). As far as known neither
affected CyberTrain's own tests.

- **A Hash literal handed through a long chain of locals into a
  constant.** `a = {"x"=>1}; b = a; c = b; d = c; e = d; f = e; DEEP = f`,
  then a method that stores `DEEP["y"] = "s"`, raised `TypeError` at run
  time: "cannot store a String key with a String value into a hash Spinel
  typed as String-keyed with Integer values".
- **A `case` of 17 or more arms yielding Arrays**, assigned to a local that
  is then pushed to, lost the push: the Array was copied, as in 3.

## Runtime cost

On examples/blog, one core, about a fifth of each request was thread
hand-offs and another fifth collection and malloc/free on 2026.09.12;
neither can be changed from the application except by allocating less. The
items below are read against the pin 2026.12.21.20494 (cb807c61bc) and
matz/spinel a67486ba6e (2026-12-22); nothing was compiled or run for them.

### 4. Parking a fiber goes through the monitor thread

Status: fixed upstream, read; closed ("Item register"). The scheduler's hand-offs leave the global
lock (matz/spinel #8702), and a green thread's run wakes the monitor only
when the monitor would look too late (#10024,
test/thread_preempt_after_io_wake.rb). Both are ancestors
of the pin. In the pin's lib/sp_sched.c the monitor's condition variable
(`g_sysmon_cv`) is signalled only when the monitor is idle. No upstream test
counts `futex` calls. CyberTrain never had a workaround.

- What happens on 2026.09.12: a connection's fiber that parks on
  `wait_readable` is woken through the scheduler's monitor thread and
  `g_sched_lock`, costing about ten `futex` calls per request.
- Program: examples/blog in production mode, `SPINEL_WORKERS=1`,
  `GET /articles`, `strace -f -c` over keep-alive requests.
- Asked of Spinel: nothing further.

### 5. At one worker, most collections are full, and the sweep is handed to another thread

Program: examples/blog in production mode, `SPINEL_WORKERS=1`, `GET
/articles` with 16 keep-alive connections, with `SPINEL_GC_PHASES=1`.

**(a) Nearly every collection is a full one.** Status: fixed upstream,
workaround still in place, read. matz/spinel #12747 (4f427bb71f) adds
`SP_GC_PROMOTED_DEAD_FLOOR` to lib/sp_gc.c, so promoted garbage of a few MB
no longer takes the full cadence to every cycle; its test is
test/gc_full_cadence_request_garbage.rb. The commit is an ancestor of the
pin. Aging is still off while the slab allocator is on (lib/sp_gc.c:1691),
so the second half of the request, aging that works with the slab, is not
written. CyberTrain still sets `SPINEL_GC_FULL_INTERVAL=8` in the Dockerfile
`cybertrain new` writes (cybertrain/cli/templates.rb) and in
examples/blog/Dockerfile; whether the pin still needs it was not measured.

- What happens on 2026.11.04.7026: a server's in-flight requests are garbage that the minor
  collections promote and the full collections then free, so the full
  cadence falls to every cycle and the whole live set is marked each time.
- Asked of Spinel: make aging work with the slab, so that a request's
  objects die young.
- Not reported upstream.

**(b) The sweep goes to a thread that shares the CPU.** Status: fixed
upstream, read. matz/spinel #11646 (test/gc_one_cpu_sweeps_inline.rb, made
stricter by #11697) starts no sweeper thread when the process may use one
CPU, and the collector sweeps under its own stop. Both are ancestors of the
pin. CyberTrain never set `SPINEL_GC_CONC=0`.

- What happens on 2026.11.04.7026: the collector hands the sweep to a sweeper thread even at
  `SPINEL_WORKERS=1` on one CPU, and the sweeper preempts the worker.
- Asked of Spinel: nothing further.

### 6. The system allocator

Status: documented upstream, read. Spinel's docs/spin.md keeps the platform
allocator as the default and offers jemalloc through the manifest's
`allocator` field (fd2e348c33), and the runtime's own slab allocator for
objects and strings is on by default (d43371a801, docs/thread.md); both are
in the pin. CyberTrain's generated spin.toml offers `allocator = "jemalloc"`
as a commented-out line (cybertrain/cli/templates.rb). The effect on the
pin was not measured.

- What happens on 2026.09.12: linking jemalloc gives 1.3 to 1.4 times the
  requests on the dynamic pages; on 2026.10.09-7009 it no longer helped
  (see E).
- Asked of Spinel: nothing; docs/spin.md makes the allocator the program's
  choice.

### 7. A `Mutex` on the request path stalls for seconds

Status: upstream unknown, not reduced, and not retried on the pin; no
commit in Spinel's Mutex and scheduler history was found with a test of
this shape (read).

- What happens: a `Mutex#synchronize` taken on every request (a
  process-wide cache) stalled requests for seconds with `SPINEL_WORKERS=2`;
  the two-core benchmark failed about one run in two with wrk timeouts or a
  dead server, and five of five passed once the lock was gone (rule 57).
- Today: no locks on the per-request path (cybertrain/template/helpers.rb
  `Helpers.route_key`).
- Asked of Spinel: find why an uncontended lock between two workers can wait
  that long (a fiber holding it while parked, or a missed wake-up).
- Not reported upstream.

## Typing and code generation

Each made code slower than it reads; all but the two block rows are in
rule 56. `spinel --emit-types` and `-S` find them. The last column says
what was read in the pin's source (2026.12.21.20494); nothing was run.

| What happens | Cost | What would fix it | In the pin (read) |
| --- | --- | --- | --- |
| `"#{v}"` allocates and copies even when `v` is a String | an object per call | skip the copy for a single String interpolation where the result is never mutated (CRuby's `"#{s}"` is a new, unfrozen String too) | not checked |
| `Array#clear` anywhere makes that Array `sp_PolyArray` | every element access is dynamic | keep the element type through `clear` | not checked |
| An Array of the class that holds it is `sp_PolyArray` | same | type self-referencing element Arrays | not checked |
| A Hash with object values boxes them | every lookup is polymorphic | infer the value type | not checked |
| A nullable object parameter is boxed, and so is what returns it | the method's result is polymorphic | a nullable object type | not checked |
| A block (`each`, `map`, `times`) allocates a Proc and closure cells per call | the template interpreter's loops had to become `while` | inline blocks of known methods | not checked |
| `each { return ... }` compiles to `setjmp` and a Proc | slow early exits | a non-local return without `setjmp` when the block is inlined | not checked |
| `String#to_sym` searches the symbol table linearly | O(symbols) per call | a hashed symbol table | **fixed**: the generated `sp_sym_intern_n` looks the name up in a hash table (src/codegen.c) |
| `str << int` makes a one-character String | an object per byte | append the byte directly | **fixed** for a codepoint below 0x80 by matz/spinel#9342 (e28371eb4b, test/str_append_ascii_int.rb) and for a binary receiver by 9a79bfef1e: both hand back a cached one-byte String (`sp_hdr_char`, lib/sp_str.c). A codepoint of 0x80 or more still allocates one (`sp_int_codepoint_to_str`, lib/sp_cold.c) |

## FFI and tools

- **`ffi_source` shares a translation unit with the runtime** (rule 59).
  Status (read on the pin and on origin/HEAD, nothing compiled): Spinel
  declares each `ffi_func` under a private name bound by an asm label and
  makes an `ffi_source` call to a function nothing declares a build error
  (matz/spinel #10255, `test/reject/ffi_source_undeclared_call.rb`), and
  `docs/FFI.md` documents both. The fragment therefore declares what it
  calls or includes the header. CyberTrain declares what it calls in
  `cybertrain/db/sqlite_ffi.rb` (rule 59, permanent); whether the private
  name removes the "conflicting types" error rule 59 names was not built.
- **A `:str` return always copies.** Spinel builds the result String by
  `strlen` (`docs/FFI.md`), so every SQLite text column read is a new
  String. A borrowed or into-buffer return would let a caller avoid them.
- **`--emit-types`** was the most useful tool. Naming the call site that
  widened a method to untyped is in the pin (read, not run): `--warn-widen`
  prints, under each widened slot, the chain from the value that widened it
  to where the untyped was born, and `--emit-types` records the same chain
  as `why` (`docs/emit-types.md`; `--warn-widen` is 0e3b33dd76, matz/spinel
  #4561).
- **`SPINEL_ALLOC_REPORT` / `SPINEL_ALLOC_SITES`** gave deterministic object
  counts, which is what made progress measurable on a VM with 5 to 15% run
  to run noise. The request for names instead of offsets is met upstream
  (read, not run): `SPINEL_ALLOC_SITES` names a site by its Ruby method
  when `--profile`'s symbol map sits beside the binary, else by the C
  function (ca2cd32958, matz/spinel #10050, in the pin;
  `docs/profiling.md`).
- **`--cc=<wrapper>`** is how a generated C file can be patched with
  `fprintf`s before it compiles; it found F.

## Regressions in newer packages

Every status below was read from matz/spinel at a67486ba6e (2026-12-22)
and the pin 2026.12.21.20494; D's program was also run on 2026-12-22. A, C, F,
G, H, I and J are closed, and their rows in "Item register" are their
record.

### A. A receiverless call with a block inside `instance_eval` is `NoMethodError`

**Status: closed (Item register).** Fixed upstream by matz/spinel #10254
(52e01f920b; test/instance_eval_bare_call_block_params.rb), in the pin
(read).

### B. `ffi_func` functions are declared under private names

**Status: documented upstream, in the pin (read).** matz/spinel #10255
(8dae0fd04f; test/reject/ffi_source_undeclared_call.rb) makes an
`ffi_source` call to a function nothing declares a build error, and
docs/FFI.md says a fragment declares what it calls or includes the header.
CyberTrain declares what it calls in cybertrain/db/sqlite_ffi.rb (rule 59,
permanent).

The runtime declares each `ffi_func` under a private name bound to the
real symbol by an `__asm__` label, so a fragment calling one by its C name
without declaring it has no declaration of its own; the build refuses it.
The private names stay, and nothing is asked of Spinel.

### C. Generated C that does not compile

**Status: closed (Item register).** Fixed upstream by matz/spinel #10258
(test/dispatch_result_boxed_after_backstop.rb) and #10259
(test/attr_write_boxed_recv_to_s.rb), and for the refusal by #10525
(test/hash_widened_through_return.rb) and #10524
(test/hash_one_class_values_param.rb), all in the pin (read).

### D. `String#to_i` on more digits than an Integer holds raises `RangeError`

**Status: by design upstream, in the pin.** Run on 2026-12-22,
rechecks/2026.11.15.7033/r25_to_i.rb raises RangeError past 2**63-1.
412a2200c8 (Matz,
2026-05-27, "runtime: to_i / Integer() on overflowing input raise
RangeError") makes the raise deliberate; docs/int-overflow.md gives `raise`
as the default mode, and docs/limitations.md lists Integer overflow under
"By design". Nothing is asked of Spinel.

`"99999999999999999999".to_i` raises `RangeError: integer overflow parsing
"99999999999999999999"`; CRuby returns a Bignum. `--int-overflow=promote` is
experimental in docs/int-overflow.md's words.

CyberTrain length-checks digits before `to_i` (rule 25, permanent): for
example `HttpClient.content_length` in cybertrain/http_client.rb accepts at
most 18 digits.

### E. More allocation per request

**Status: a measurement with no reduced program; no upstream commit or test
addresses it (read), and it has not been measured on the pin.** Nothing in
CyberTrain is written around it.

Measured on 2026.10.09-7009: an article page allocated 852 objects instead
of 511 on 2026.09.12 (same source): about 136 more boxed Arrays from
`each_key` on a polymorphic Hash (`sp_poly_each_elem`), about 92 more
Strings inside `sp_StrPolyHash_set`, and about 50 more internal objects.
The last measurement, on 2026.11.04.7026 (`SPINEL_ALLOC_REPORT`, 200
`GET /articles` over 30 articles), counted 650,411 objects against 658,405
on 2026.10.27.7020.

### F. A call whose result is always nil is dropped when passed to a typed parameter

**Status: closed (Item register).** Fixed upstream by matz/spinel #10260
(c624e3632b; test/nil_call_argument_keeps_side_effects.rb), in the pin
(read).

### G. `<<` of a binary String keeps UTF-8, then a Regexp raises

**Status: closed (Item register).** Fixed upstream by matz/spinel #10262
(9bd5148fd0; test/str_append_binary_encoding.rb), in the pin (read).

### H. A forwarded block's value loses an application class

**Status: closed (Item register).** Fixed upstream by matz/spinel #10415
(a9b673aed5; test/block_forward_value_class.rb), in the pin (read).

### I. A constant written `Array.new(n) { Obj.new }` is refused

**Status: closed (Item register).** Fixed upstream by matz/spinel #10735
(711c13241e; test/object_array_constant_array_new.rb) and #10786
(f14fd540a0; test/object_array_constant_path_array_new.rb), in the pin
(read).

### J. With the slab off, AddressSanitizer finds a thread's captured variables freed before it runs

**Status: closed (Item register): not a Spinel behaviour (read).**
lib/sp_fiber_ctx.h at the pin requires the runtime and the program both to
be built with AddressSanitizer, and the report came from a program built
with it linked to a runtime built without it. The frozen-String report found
beside it is fixed by matz/spinel #11138 (a794e3f2cf;
test/string_dedup_outside_slab.rb), in the pin.

### L. `SPINEL_WORKERS=N` counts main, which a server keeps waiting: 2 runs on one worker

Status: documented upstream as how Spinel works, workaround in place
(permanent, spikes/NOTES.md rule 22). Read: docs/thread.md at the pin
2026.12.21.20494 says so (da4485a580, "docs/thread.md: a main that only
joins counts among SPINEL_WORKERS", an ancestor of the pin). Nothing was
run on the pin.

An explicit `SPINEL_WORKERS=N` counts main among the N workers and starts
N-1 helpers (`sp_sched_start_workers`). With helpers present, main runs no
thread it did not start on itself, so a program whose main only starts
threads and joins them, as a server's main does, has N-1 OS threads of
work. At N=2 that leaves one OS thread for every request.

- **Without a server** (4 CPU-bound threads; main joins them):

  ```ruby
  def burn(n)
    x = 0
    i = 0
    while i < n
      x = (x * 31 + i) % 1000003
      i += 1
    end
    x
  end
  t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  c0 = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
  ths = []
  4.times { ths << Thread.new { burn(150_000_000) } }
  ths.each(&:join)
  wall = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
  cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - c0
  puts "wall=#{wall.round(2)} cpu=#{cpu.round(2)} parallelism=#{(cpu / wall).round(2)}"
  ```

  By docs/thread.md, at `SPINEL_WORKERS=N` above 1 the CPUs used
  (cpu / wall) are N-1, and at 1 main runs every thread itself. This
  program was not run on the pin.
- **What upstream says.** docs/thread.md, in "The execution model": a
  program whose main only starts threads and joins them has N-1 OS threads
  of work under `SPINEL_WORKERS=N`, `SPINEL_WORKERS=2` runs every thread on
  one helper, and such a program is given `SPINEL_WORKERS=N+1` or no
  variable. A new thread, whoever starts it, is placed on the helper with
  the fewest threads.
- Today: each of the `server`, `worker` and `feeds` roles sets
  `SPINEL_WORKERS` to `workers + 1` when `workers > 1`
  (`Application.spinel_workers`, `Application.spinel_workers_for`,
  cybertrain/application.rb, used by cybertrain/roles/*.rb), as the
  document prescribes (spikes/NOTES.md rule 22).
- Asked of Spinel: nothing; the use is documented.

## From spikes/NOTES.md, not written up before

Behaviours CyberTrain works around that were recorded only as rules in
spikes/NOTES.md: K and M, and rules 64 and 65. Every status below was
established by reading matz/spinel at the pin (2026.12.21.20494); nothing
was compiled.

### K. `puts` on a nil-only receiver does not compile once the TLS layer is in the program

Rule 78. When a receiver's type is nil-only (Logger's `@io` in a program
that never gives a logger an io), `@io.puts(line)` goes through the IO
dispatch, and once cybertrain/net/tls (Spinel's openssl package) is in the
program the dispatch's fallback does not compile: `passing argument 2 of
'sp_File_puts_bin' from incompatible pointer type
[-Werror=incompatible-pointer-types]`, an `sp_String *` where sp_io.h
wants a `const char *`. The program that shows it
(spikes/rechecks/nil_only_puts_openssl.rb):

```ruby
require "openssl"
class Lg
  def initialize = (@io = nil)
  def log(line)
    @io.puts(line) if @io
    nil
  end
end
Lg.new.log("hello")
puts "ok"                # CRuby: ok
```

Any class in the program that defines `puts(*args)` (OpenSSL::Buffering
does, so `require "openssl"` is enough) makes the dispatch hold the
argument as its handle.

- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r78_puts_nil_io.rb and
  rechecks/nil_only_puts_openssl.rb print CRuby's result. matz/spinel#11129
  ("puts and print on an IO known only at run time write a held String's
  bytes", 8ec94a54ee; test/poly_io_puts_print_string_local.rb) is an
  ancestor of the pin. It fixes `print` (`sp_File_write_bin`) with it.
- Today: `Logger#write_now` calls `@io.write(line)` on a line that
  `Logger.format_line` ends with a newline (cybertrain/logger.rb, rule 78),
  and test/logger_tls.rb is the regression program. Nothing is asked of
  Spinel; `Logger#write_now` can go back to `@io.puts(line)` when the item
  is closed.

### Rules 64 and 65: roots that were missing

- **Rule 64, class variables were not GC roots**: `@@x` compiled to a C
  static that `sp_mark_user_globals` never marked, so an object reachable
  only from it was freed. Status: fixed upstream, workaround still in
  place (read). da29fd2ccf ("Mark class variables as GC roots", fixes
  issue #4864; test/cvar_gc_root.rb) is an ancestor of the pin.
  CyberTrain keeps objects out of class variables (test/harness_gc.rb).
- **Rule 65, a call's result in an argument list was not rooted while a
  later argument allocated** (`File.join(home, "spinel",
  "#{tag}.lock")` read freed memory on macOS CI). matz/spinel#8842
  (817113f1e3; test/path_call_args_rooted.rb), an ancestor of the pin,
  holds an argument that builds a new value while a later one allocates
  (read). CyberTrain keeps building the allocating argument first, in a
  local (cybertrain/cli/toolchain.rb); the rule is marked Permanent
  (item 1).

### M. `gets` on STDIN does not flush a partial STDOUT line first

- `STDOUT.write("A> "); STDIN.gets` on a terminal shows `A> ` only after
  the line is read; CRuby shows it before the read blocks, since it writes
  a terminal through on every write (spikes/NOTES.md rule 83).
- Status: fixed upstream, workaround still in place (read).
  matz/spinel#11193 ("STDOUT on a terminal is written through, as CRuby's
  is", 820b9a6a6e; packages/pty/test/pty_stdout_written_through.rb) is an
  ancestor of the pin: STDOUT is unbuffered when the program starts on a
  terminal, so the same holds for `print` followed by `sleep` and for
  `getc`, `readline` and `read`; a file or a pipe keeps its buffering.
- Today: `Console.run` calls `flush` after its banner and after every
  prompt (cybertrain/console.rb, rule 83). Nothing is asked of Spinel.

## Found by an application built on CyberTrain

Reported on 2026-11-05 by the authors of an application built on
CyberTrain, from reduced programs: three Spinel behaviours (N, O, P) and
one refusal that is by design. N's shape is not in the framework. O and P
are two of the reasons cybertrain/net/socket.rb and `HttpClient` exist
(docs/design.md D24), which stay for the whole-request deadline and the
address policy whatever Spinel fixes.

### N. A method's return type does not follow an ivar widened through an `attr_accessor` writer, and the C does not compile

The application's pruning code hit it in `delete_batches`. CRuby prints
`0`:

```ruby
class T
  attr_accessor :a
  def initialize
    @a = 0
  end
  def h
    { "a" => @a }
  end
end
def run
  t = T.new
  n = DB.with { |c| c.changes }   # a block call on a constant defined nowhere
  t.a = t.a + n
  t.h
end
p(ARGV.size > 5 ? run : 0)
```

2026.11.04.7026 stopped in the C compiler:

```
m.rb:7: error: returning 'sp_StrPolyHash *' from a function with incompatible
       return type 'sp_StrIntHash *' [-Werror=incompatible-pointer-types]
```

- What it takes: a value of undecided type, the answer of a block call on
  an undefined constant, written to an ivar through an `attr_accessor`
  writer, and another method returning that ivar inside a Hash literal. A
  call without a block (`DB.count`) is inferred Integer and compiles;
  writing the ivar through an ordinary method's parameter compiles, and so
  does returning it in an Array literal.
- Status: passes (run), no workaround: the program above prints CRuby's
  `0`. Fixed upstream by matz/spinel#11184 (ec77509765, test
  test/hash_return_follows_late_widened_ivar.rb) and #11219 (7500fba076,
  test test/late_hash_widen_holders.rb), both in the pin 2026.12.21.20494.
  CyberTrain has no workaround for it: nothing in the framework has the
  shape.

### O. `TCPSocket.new(host, port, connect_timeout: t)` ignores the timeout

CRuby prints `err IO::TimeoutError` and `bounded`:

```ruby
require "socket"
t = Time.now.to_f
begin
  TCPSocket.new("10.255.255.1", 81, connect_timeout: 2)
  puts "connected"
rescue SocketError, StandardError => e
  puts "err " + e.class.name
end
puts((Time.now.to_f - t) < 5 ? "bounded" : "unbounded")
```

- Status: passes (run), workaround still in place: `TCPSocket.new` with
  `connect_timeout:` raises IO::TimeoutError when the time is up. Fixed
  upstream by matz/spinel#11183 (acd880f6d2, test
  test/tcp_socket_connect_timeout_unanswered.rb), which is in the pin
  2026.12.21.20494. cybertrain/net/socket.rb connects with
  `connect_nonblock` + `wait_writable` + `SO_ERROR` (spikes/NOTES.md rule
  72) and never calls `TCPSocket.new`: the connect form cuts the wait to
  the request's deadline under both runtimes.

### P. Net::HTTP against a TLS peer that accepts and never answers does not return at `open_timeout` / `read_timeout`

CRuby prints `err Net::OpenTimeout: Net::OpenTimeout`, `bounded 2.1`,
`other thread ran`. (`require "openssl"` is needed: without it Spinel's
net/http raises `an https request needs the openssl package` at once.)

```ruby
require "socket"
require "net/http"
require "openssl"
srv = TCPServer.new("127.0.0.1", 0)
port = srv.addr[1]
holder = Thread.new do
  s = srv.accept
  sleep 30
  s.close
end
ticks = 0
counter = Thread.new do
  while ticks < 100
    ticks += 1
    sleep 0.2
  end
end
t0 = Time.now.to_f
http = Net::HTTP.new("127.0.0.1", port)
http.use_ssl = true
http.open_timeout = 2
http.read_timeout = 2
begin
  http.get("/")
  puts "ok"
rescue StandardError => e
  puts "err " + e.class.name + ": " + e.message
end
el = Time.now.to_f - t0
puts((el < 10 ? "bounded" : "unbounded") + " " + el.round(1).to_s)
puts(ticks >= 5 ? "other thread ran" : "other thread stalled #{ticks}")
```

- Status: passes (run), workaround still in place: against a peer that
  accepts and never answers the handshake, or stops during a read,
  Net::HTTP ends in the timeout set, and other threads run meanwhile at
  `SPINEL_WORKERS=1`. Fixed upstream by matz/spinel#11095 (dcc46945c2,
  test packages/net/test/net_https_open_timeout.rb, which uses a peer that
  accepts and never sends a ServerHello), which is in the pin
  2026.12.21.20494. `Cybertrain::HttpClient` (D24) does the handshake and
  every read with `connect_nonblock` / `read_nonblock` and bounded waits,
  and the whole-request `deadline` and the refusal of non-public addresses
  are its own.

### A refusal of a never-reached class-method call (by design)

One of the application's tests, which loads part of the framework, met it. CRuby
prints `0`:

```ruby
module Cybertrain
end
def f = Cybertrain.config.port
puts(ARGV.size > 5 ? f : 0)
```

Spinel refuses it: `undefined method 'config' for a Class: no class in
the program defines a class method 'config' (NoMethodError)`. Deliberate
(read): src/call_plan.h defines `CR_NOMETHOD` as the program's
NoMethodError proved at compile time, src/codegen_util.c emits the
refusal, and test/collect/refusals.expected expects it. An undefined
*constant* in the same position is treated the other way: Spinel warns at
compile time and raises NameError when the code runs (src/analyze_scope.c,
src/codegen_expr.c). docs/limitations.md documents `--defer-refusals` and
`# spinel: defer-refusals`, which turn eligible refusals into a run-time
NotImplementedError.

CyberTrain asks for nothing: a file that names `Cybertrain.config` requires
cybertrain/config, which is right under CRuby too (spikes/NOTES.md rule 84).

The report's other note, that `"99999999999999999999999".to_i` raises
`RangeError` where a comparison of the parsed value works, is D, by
design in the default `--int-overflow=raise` mode (docs/int-overflow.md);
its "compare before converting" is the right shape in either mode.

## Found in phase 2 of the Rails-gap programme (2026-11-06)

Before the data-layer work (docs/design.md D42 to D50) seven checks were
compiled against 2026.11.04.7026; six passed, and this is the one that did
not.

### Q. A Range of Time or Date raises at construction; a Float Range is not a Range once boxed

CRuby accepts a Range of any comparable ends and `when Range` matches it
wherever it is held. Spinel 2026.11.04.7026 keeps a Range as two Integers.
Reduced from the spike's first program (a `test "..."` block each):

```ruby
def ends_of(v)
  out = Array.new(0) { "" }
  case v
  when Range
    out << v.begin.to_s
    out << v.end.to_s
  end
  out
end

test "Float range through a boxed value" do
  assert_equal ["1.5", "2.5"], ends_of(1.5..2.5)
end

test "String range through a boxed value" do
  assert_equal ["a", "z"], ends_of("a".."z")
end

test "Time range in a Hash value" do
  t1 = Time.utc(2026, 1, 1)
  t2 = Time.utc(2026, 2, 1)
  h = { created_at: t1..t2 }
  assert_equal 2, ends_of(h[:created_at]).size
end
```

On 2026.11.04.7026 the build accepts it. The first test fails: `1.5..2.5`
is not matched by `when Range` once passed through the boxed parameter
`v`, so `ends_of` answers an empty Array. The second passes. The third
raises `TypeError: no implicit conversion of Time into Integer` when
`t1..t2` is built (spikes/rechecks/float_range_boxed.rb, and
spikes/rechecks/container_shapes.rb for the String and Integer Ranges).

The second program reads the same Ranges directly, with no boxed value:

```ruby
test "Float range direct" do
  r = 1.5..2.5
  assert_equal 1.5, r.begin
  assert_equal 2.5, r.end
end

test "Range.new of Times" do
  t1 = Time.utc(2026, 1, 1)
  t2 = Time.utc(2026, 2, 1)
  r = Range.new(t1, t2)
  assert_equal 2026, r.begin.year
end

test "Integer range is a Range in a case" do
  v = 1..5
  seen = case v when Range then "range" else "other" end
  assert_equal "range", seen
end
```

On 2026.11.04.7026 a Float (and a String) Range reads back directly, and an
Integer Range is matched by `case ... when Range`, but `Range.new(t1, t2)`
raises the same `TypeError` as the literal `t1..t2`, and so does a Range
of `Date` ends.

- Status: closed on 2026-12-27: the rule 86 programs
  of spikes/rechecks/2026.11.15.7033/, and spikes/rechecks/float_range_boxed.rb
  and container_shapes.rb, print CRuby's result. matz/spinel#10998 ("Ranges of Times and
  of the program's comparable objects"; test/time_range.rb) builds ranges
  over Times and objects, and #11639 ("A boxed Range of Float, Time or
  object ends is a Range to when, in and a class value"; test
  test/range_boxed_any_ends_is_range.rb) makes a boxed Range of Float,
  Time or object ends match `when Range`, `in Range`, `is_a?` and
  `is_a?(Enumerable)`. Both are ancestors of the pin 2026.12.21.20494.
  #11639 was sent from this project.
- What CyberTrain does with it (docs/design.md D43, D48 and D267):
  `where(col: a..b)` (cybertrain/relation.rb) and the validator options
  `inclusion:` / `exclusion:` and `numericality: { in: }`
  (cybertrain/validator.rb) take Integer, Float, String, Time and Date
  ends, either end open. The compiled tests are
  test/relation_rails_where.rb, test/validators.rb and
  test/model_declarations_rails.rb. `where_between(col, from, to)` stays
  as a method of its own.

## Found in phase 3 of the Rails-gap programme (2026-11-09)

Before the jobs-and-outbound work (docs/design.md D51 to D57) six checks
were run against 2026.11.04.7026 (cron over a DST change, `rescue` arms
for application classes, respawning a dead thread, the HTTP client with
zlib linked, a multipart mail, and same-named methods on distinct
receivers); all six passed, and this was found while writing the second.

### R. A `rescue` arm naming a qualified class the program does not define

CRuby evaluates a `rescue` arm's class when the arm is tried, so an arm
naming a constant that does not exist raises NameError, which the caller
sees. Spinel 2026.11.04.7026 resolves the arm by its last segment instead.
With `Outer` defined and `Missing` defined only at top level:

```ruby
module Outer; end
class Missing < StandardError; end

begin
  raise Missing, "m"
rescue Outer::Missing => e
  puts "rescued by Outer::Missing"
rescue NameError => e
  puts "NameError in arm"
end
```

CRuby raises `NameError: uninitialized constant Outer::Missing` from the
arm; the compiled program prints "rescued by Outer::Missing", with no
warning at compile time (`p Outer::Missing` in an expression does raise
NameError). With no `Missing` anywhere the arm never matches and the next
arm is tried.

When a middle segment is missing and the last one names a class defined
elsewhere, the whole `begin` / `rescue` swallows every exception and runs
no arm:

```ruby
module Outer
  module Net
    class TimeoutError < StandardError; end
  end
end
class AppError < StandardError; end

def inner(log)
  begin
    raise AppError, "boom"
  rescue Outer::Mailer::TimeoutError => e
    log << "arm Mailer"
  rescue AppError => e
    log << "arm AppError"
  end
  nil
end

log = []
begin
  inner(log)
rescue StandardError => e
  log << e.class.name
end
p log
```

CRuby prints `["NameError"]`; the compiled program prints `[]` (the
generated C catches everything and only evaluates the missing class). The
compiler warns "uninitialized constant Outer::Mailer: defined nowhere in
the program (raises NameError when reached)". Without a `TimeoutError`
elsewhere the program raises NameError as CRuby does, and classes that
exist resolve by their full name (`rescue A::TimeoutError` and `rescue
B::TimeoutError` side by side each catch their own).

- What CyberTrain does with it (phase 3): the generated `run_job` names only
  classes the program defines before the job's body runs (core classes,
  framework classes whose file the core loads or gen/app.rb requires
  before the jobs, and application classes that load first; anything else
  is a build error from cybertrain/generator/job_scan.rb; spikes/NOTES.md
  rule 89).

A third shape, where every class exists (spikes/NOTES.md rule 81, found
on 2026-11-05 in cybertrain/console.rb, run again on 2026-11-11 on
2026.11.04.7026): a relative path in a `rescue` arm whose first segment
names a module that holds a class of the same name.

```ruby
module Outer
  module Inner
    class Inner; end
    class Oops < StandardError; end
    def self.boom = raise(Oops, "x")
  end
end
module Outer
  module User
    def self.run
      s = "none"
      begin
        Inner.boom
      rescue Inner::Oops => e
        s = "oops"
      rescue StandardError => e
        s = "std"
      end
      s
    end
  end
end
puts Outer::User.run
```

CRuby prints `oops`. Spinel 2026.11.04.7026 warns "uninitialized
constant Inner: defined nowhere in the program (raises NameError when
reached)" for the `rescue Inner::Oops` line and the program prints
`none`: no arm ran, not even `rescue StandardError`, and the exception
did not leave the `begin`. Without `class Inner` inside `Inner` both
agree, and the same path outside a `rescue` (`Inner.boom`, two lines up)
resolves. It is the second program's failure, the whole `begin`
swallowing the exception, reached from a constant that does exist.

- What CyberTrain does with it: a rescued class is spelt from the top
  (`rescue Cybertrain::Template::SyntaxError`, cybertrain/console.rb), and
  the warnings `spin test` prints are read (spikes/NOTES.md rule 81).
- Status: passes (run), workaround still in place, for the first two
  programs and the third: rechecks/2026.11.15.7033/r89_rescue_gone.rb,
  r89_rescue_missing.rb and r81_rescue_relative.rb print CRuby's result,
  and a `rescue` arm naming an undefined constant raises NameError from
  the arm. Fixed upstream for the first two programs by
  matz/spinel#11650 ("A rescue clause naming a path that fails past its
  first name raises NameError when reached"; test
  test/rescue_path_undefined_constant_raises.rb, whose header is rule 89's
  shape), with #11689 and #11690, all ancestors of the pin 2026.12.21.20494.
  The arm finds the segment of the path the lookup fails on, reading left
  to right as CRuby does, and raises that segment's NameError when an
  exception reaches the arm; an arm is not matched by its last segment
  when the module before it holds no such constant. No upstream commit or
  test was found for the third program (rule 81's module that holds a
  class of its own name). The workaround is still in place: the
  framework spells rescued classes from the top and the generated
  `run_job` names only classes the program defines.
- Still asked of Spinel: resolve a relative path in an arm as the same
  path is resolved in an expression (lexical scope first, so `Inner::Oops`
  is `Outer::Inner::Oops`). Not reported upstream.

### S. A `yield` passed as an argument runs the block twice when blocks differ in type

A method that passes `yield` straight to another method whose parameter
goes through a `case` runs the block twice under Spinel 2026.11.04.7026
when the method is called with blocks of different value types:

```ruby
module C
  def self.str(v)
    case v
    when nil then ""
    when String then v
    else v.to_s
    end
  end
end
module M
  def self.f
    C.str(yield)
  end
end
N = Array.new(0) { "" }
a = M.f do
  N << "a"
  "one"
end
b = M.f { 42 }
puts "#{a} #{b} #{N.join(",")}"
```

CRuby prints `one 42 a`; the compiled program prints `one 42 a,a`. With
`{ "s" }` in place of `{ 42 }` (one value type at every call site) the
block runs once. The `&block` form, `def self.g(&block) =
C.str(block.call)`, called the same way, runs it once.

- What CyberTrain does with it (phase 3): Cybertrain::Cache's `fetch`,
  `fetch_hash`, `fetch_array` and `fetch_int` assign the block's value to
  a local before casting it (`computed = yield; value =
  Cast.str(computed)`; spikes/NOTES.md rule 90).
- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r90_yield_arg.rb prints CRuby's result. Fixed
  upstream by matz/spinel#11643 ("A yield
  passed as an argument runs its block once; a method called again from
  its own block runs its own arguments"; test
  test/yield_argument_runs_block_once.rb, the `C.str(yield)` shape), an
  ancestor of the pin 2026.12.21.20494. The fetch family keeps its local
  (cybertrain/cache.rb).

### T. `exit` on a thread other than the main one ends only that thread

```ruby
def die_later(code)
  Thread.new { sleep(0.2); exit(code) }
end
die_later(1)
sleep(1.0)
puts "main still alive"
```

CRuby exits with status 1 and prints nothing: `exit` raises `SystemExit`,
which ends the process. Compiled with Spinel 2026.11.04.7026 the program
prints `main still alive` and exits 0: only the thread that called `exit`
ended.

- What CyberTrain does with it (phase 3): the feed supervisor
  (cybertrain/background/supervisor.rb) never calls `exit`; after a feed's
  repeated deaths it logs the FATAL line and sets
  `Background.feeds_failed?`, and the `feeds` role's main thread
  (`Roles::FeedsRunner#run_feeds_threads`, cybertrain/roles/feeds.rb)
  stops the feeds and returns 1, the status `Main.run`'s caller exits
  with (spikes/NOTES.md rule 91).
- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r91_exit_thread.rb prints CRuby's result. Fixed
  upstream by matz/spinel#10978 (2bad8cbc76,
  "An exit in another thread ends the program from any wait main is
  in"; test test/thread_exit_raises_in_main.rb), an ancestor of the pin
  2026.12.21.20494. The supervisor's flag and main's return stay.

## Found in phase 4a of the Rails-gap programme (2026-11-10)

These were found writing the web layer (docs/design.md D58 to D63).

### U. A `def` inside a block that never runs defines the method anyway

```ruby
module Concern
  def class_methods(&block) = nil
end
module Gate
  extend Concern
  class_methods do
    def per_page = 50
  end
end
class C
  include Gate
end
puts "#{C.new.respond_to?(:per_page)} #{Gate.respond_to?(:per_page)}"
```

CRuby prints `false false`: the block never runs, so `per_page` is never
defined. Compiled with Spinel 2026.11.04.7026, which does not carry
matz/spinel#11683, the program printed `true false`: the `def` was
compiled as an instance method of `Gate`, the code around the block, and
`C` had it through the include.

- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r93_def_in_block.rb prints CRuby's result.
  matz/spinel#11683 (c333b37334, "A block a class body hands to a method that never uses its
  block defines nothing", test/def_in_block_never_run.rb, which holds the
  Concern / class_methods / Gate / per_page program) is an ancestor of the
  pin 2026.12.21.20494.
- What CyberTrain does with it: a concern's `class_methods do def x ... end
  end` is written by gen as `def self.x` on the concern, with a forwarder
  in the including classes, from a copy of the concern whose
  `class_methods` block is blank (cybertrain/generator/concerns_emitter.rb,
  docs/design.md D60, spikes/NOTES.md rules 92 and 93).
- Upstream's fix leaves out the block of a call on `self` in a class or
  module body when the method is a `def` of the program's and no `def` of
  that name uses its block (a `yield`, a read of the block parameter, `&`,
  `...`, a `super`), is redefined another way, or is removed. A method only
  such a block would have defined is then defined nowhere, so a call of it
  is refused when the program is built. Blocks handed over in a loop, on
  another receiver, or to a method that tests or keeps its block parameter
  without calling it still define their methods.

### A refusal inside a block that never runs (by design)

`ActiveSupport::Concern#included(base = nil, &block)` in CyberTrain does
nothing with its block, so a concern's `included do before_action :x end`
never runs under CRuby. Spinel 2026.11.04.7026 compiled the block anyway,
resolved `before_action` on the block's `self`, the concern module, and
refused the program ("unsupported call: ... (CallNode `before_action`)"),
though Cybertrain::Controller defines `before_action`. This is the
ahead-of-time NoMethodError of "A refusal of a never-reached class-method
call" above, met from a receiver Spinel knows;
Spinel documents the refusal in docs/limitations.md ("A call that cannot
exist is refused at compile time, not raised at run time"). CyberTrain asks
for nothing: `ActiveSupport::Concern` defines a no-op for each declaration
an `included` block may make (cybertrain/active_support.rb, spikes/NOTES.md
rule 92). The stubs cover only the declarations themselves: a call inside a
block in the block, such as the `where` of `scope :visible, -> { where(hidden:
0) }` in a model concern's `included`, is refused the same way, and
stubbing every Relation method on the concern would give those names a
second return type (rule 34). So gen does not let Spinel see the blocks at
all: it loads each concern from a copy in `gen/concerns/` with its
`included` and `class_methods` blocks blanked, and splices their bodies into
the including classes (cybertrain/generator/concerns_emitter.rb; docs/design.md
D60).

- Status: upstream unknown for this shape, though the refusal of a call
  that cannot exist is documented upstream as a limitation; read, not run. matz/spinel#11683 (c333b37334, an
  ancestor of the pin 2026.12.21.20494) leaves out the body of a block
  handed to a method that never uses its block, which is how `included`
  is written, but its test (test/def_in_block_never_run.rb) checks `def`s,
  not a refused call, and no concern's `included` block was compiled on
  the pin. CyberTrain keeps the stubs and the blanked copies
  (spikes/NOTES.md rule 92, marked Permanent).

### V. `strftime` with a built pattern on a Time or Date returns the pattern

In `Template::Helpers#time_tag`, a value narrowed by `case value when
Time` from a slot that can also hold a Date, formatted with
`value.strftime(pattern)` where `pattern` is a String built at run time
(from `format:`), returned `pattern` itself, unformatted, under Spinel
2026.11.04.7026; CRuby formats it.
The variant that takes a literal pattern formatted correctly.

- Status: passes (run, 2026-12-23), workaround still in place. With
  `Strftime.walk_fields` cut down to `time.strftime(pattern)`, a program
  that requires the whole framework formats a Time and a Date with a built
  pattern. matz/spinel#11784 (7c9deb5e49,
  test/poly_builtin_arm_string_arg_not_answer.rb) fixes a shape sent from
  this project and is an ancestor of the pin; the pin was not run.
- What CyberTrain does with it: `Strftime.walk` (cybertrain/strftime.rb;
  reached from `Template::Helpers.time_tag_strftime` and `I18n.l`) parses
  the pattern and calls `strftime` with a literal for each directive it
  supports, applying flags and widths itself, and raises for an unknown
  directive (spikes/NOTES.md rule 96).
- Asked of Spinel: nothing.

### W. An ivar String passed to a stored lambda is refused

examples/blog's program was refused with "a String is passed through `a
proc.call` ..." at `Views.component_builder.call(@name, kwargs)` in
`Cybertrain::Component`, where `component_builder` is a lambda stored on
the `Views` module and `@name` a String ivar; the same call with a fresh
local (`name = "#{@name}"`) builds. It showed only in the blog's
program, so the trigger needs more of a program than that line.

- Status: fixed upstream, workaround still in place; read, not run. W
  itself was never reduced. matz/spinel#11801 (64138b9003, "A
  proc read through a reader or an ivar reaches only the procs stored
  there", test/proc_reader_reach_skips_unrelated_appender.rb, whose first
  case is `Views.builder.call(@name)` beside an appending lambda) and #11860
  (d64baa0514, "A proc call through a reassigned parameter counts the proc
  its caller passed", no test) are ancestors of the pin; both were sent
  from this project. The blog was not rebuilt without the copy, so whether
  they were all of W is not known.
- What CyberTrain does with it: `Component` passes the interpolated local
  (cybertrain/component.rb, spikes/NOTES.md rule 97).

### X. Type inference does not converge in examples/blog's generator

`spin run gen` in examples/blog stopped at the compile of `bin/gen.rb`
with "type inference did not converge in 128 rounds" after one change to
`Gen::Runner.run`: holding the controller scan and the concern scan of
`app/controllers` in locals and passing both to two emitters. Bisected to
that change.

- Status: passes (run, 2026-12-23), workaround removed: bin/gen.rb of
  examples/blog compiles with no convergence warning. No upstream commit
  with this shape was found; matz/spinel#11785 (35cdcbe115,
  test/default_object_array_param_converges.rb), sent from this project,
  fixes a different one.
- The workaround is gone from the code: `Runner.run` holds the controller
  scan and the concern scan of `app/controllers` in locals and passes both
  to `ControllersEmitter.emit` and `ConcernsEmitter.emit`
  (cybertrain/generator/runner.rb), the shape that did not converge.
  spikes/NOTES.md rule 94 says no workaround is kept, and is not set to
  Closed.

## Re-checked on 2026-11-11

Five rules of spikes/NOTES.md that describe a Spinel behaviour and have a
reduced program were never written up here. Their upstream status is read
in matz/spinel at a67486ba6e (2026-12-22) against the pin
2026.12.21.20494, and the programs of rules 82 and 88 were run on
2026-12-22 (the top of this document). Rule 81 is under R (its third shape); 82 and
88 are Y and Z below, both found while building phases 1 and 2 and worked
around across the framework since.

### Y. A lambda written into a module-body ivar never learns its parameter's type

Status: passes (run), workaround still in place:
rechecks/2026.11.15.7033/r82_module_ivar_lambda.rb prints CRuby's result.
Fixed upstream by matz/spinel#11800, which the pin carries.

Rule 82, found on 2026-11-05 in test/template_integration.rb once
`Controller#render_template` called `Views.helpers_builder`.

```ruby
class Ctl
  def session = "sess"
end
class H
  def initialize(c)
    @c = c
  end
  def who = @c.session
end
module V
  @b = ->(c) { H.new(c) }
  def self.b = @b
end
puts V.b.call(Ctl.new).who
```

CRuby prints `sess`. Compiled with Spinel 2026.11.04.7026 the program
built with no warning and raised `undefined method 'session' for an
instance of Integer (NoMethodError)`: the lambda's parameter kept the Integer default, so
`H.new` was handed the object as an Integer.

- What it takes: the lambda literal as the initialiser of a module-level
  ivar in the module body, called with an argument through a reader.
- What CyberTrain does with it: every stored lambda of the framework is
  made in a method: `Views.default_url_resolver`,
  `Views.default_helpers_builder` and `Views.default_component_builder`
  (cybertrain/views.rb) and `Assets.empty_resolver`
  (cybertrain/assets.rb), and spikes/NOTES.md rule 82 is not closed.
- Upstream: matz/spinel#11800, "A lambda in a module body's ivar takes its
  parameter type from the calls that reach it", with
  test/class_body_ivar_lambda_param.rb, whose first case is this program;
  sent from this project.

### Z. A stored block called with a base-class receiver runs the base class's method, not the override

Status: passes (run), workaround still in place:
rechecks/2026.11.15.7033/r88_stored_block_override.rb prints CRuby's
result. No matz/spinel commit or test with this shape was found.

Rule 88, found on 2026-11-06 while writing declared associations, where
a `before_save { |r| r.hook }` block registered by a model reached
`Cybertrain::Model`'s stub instead of the model's method.

```ruby
class Base
  @cbs = []
  def self.cbs = @cbs
  def self.add(&block)
    Base.cbs << block
    nil
  end
  def hook = nil
  def run
    out = "none"
    Base.cbs.each do |cb|
      v = cb.call(self)
      out = v.to_s
    end
    out
  end
end
class Sub < Base
  add { |r| r.hook }
  def hook = "sub"
end
puts Sub.new.run.inspect
```

CRuby prints `"sub"`. Compiled with Spinel 2026.11.04.7026 the program
printed `""`: inside the stored block `r.hook` ran `Base#hook`, though
`r` is a `Sub`.

- What it takes: a block written in a subclass's body before that
  subclass's `def` of the method it calls, stored, and later called with
  `self` from a base-class method, the method being defined on both
  classes. The block's parameter is typed from the call site in
  `Base#run`, as a `Base`, and the call in the block is bound to `Base`'s
  method instead of being dispatched on the object's class (spikes/NOTES.md
  rules 88 and 111).
- What CyberTrain does with it: no method that only stored blocks call
  has a stub on its base class: the generated `counter_cache_created` /
  `_destroyed` / `_was` / `_moved` are not on `Cybertrain::Model`
  (test/gen_models_compiles.rb, test/counter_cache_two_models.rb), and a
  job's registered block calls the concrete class's `run_job`, never
  through `Job::Base` (cybertrain/generator/jobs_emitter.rb,
  cybertrain/mailer/later.rb). Where a block would have to be stored and
  called through a base class, it is run at once instead: `respond_to`'s
  format blocks (cybertrain/format_collector.rb), a controller's
  `content_security_policy` block (cybertrain/controller.rb), a Turbo
  Stream builder's block (cybertrain-hotwire's cybertrain/template/turbo_stream_builder.rb).
  An application's own `before_save { |r| r.x }`, which is normally
  written above `def x`, is safe only because `x` has no definition on
  `Cybertrain::Model`.
- Asked of Spinel: dispatch a call on a block parameter by the object's
  class when the parameter's static class has subclasses that override
  the method, as a call on implicit self already does.
- Not reported upstream.

### Rule 66: a helper's append to a String local that is also appended to directly

Status: passes (run), workaround still in place: a small program of each
half's shape prints CRuby's result. The buffer half is fixed upstream by
matz/spinel#8259, which the pin carries. The second half of rule 66, an
instance method named `name` on a framework class, has no upstream fix
found, and cybertrain/time_zone.rb names its reader `zone_name` for it.

The buffer half: a String local that a method appended to directly two or
more times lost what a helper had appended to it through a parameter. Its
program, `def add(buf, s) = buf << s` and `def two; buf = "".b; add(buf,
"ab"); buf << "\n"; buf << "\n"; buf; end; p two`, printed `"\n\n"` on
2026.09.12. The fix is commit 9d1db5c45b (#8259, "A growable String
buffer lent to an appending parameter keeps the append"); its test,
test/strbuf_accumulator_lent.rb, appends directly before lending the
buffer, the other order from this program. The framework's habit that a
buffer filled through helpers is filled only through helpers
(test/time_zone.rb's TZif writer) is kept. Nothing is asked of Spinel for
this half.

### Rule 70: an aliased module in a `rescue` arm

Status: passes (run, 2026-12-23): test/db_transaction_api.rb with
`rescue DB::Error` put back rescues, with the whole framework in the
program. No upstream test holds a module alias in a `rescue` arm
(3f094f1c30, test/rescue_class_alias_const_early.rb, covers a class
alias). The workaround is in place.

`rescue DB::Error => e` with `DB = Cybertrain::DB` at the top of a
program that requires the whole framework matched on the names "Error" /
"DB::Error" and never caught a `Cybertrain::DB::Error`
(test/db_transaction_api.rb). A twelve-line program of that shape
(`module Cy; module DB; class Error < StandardError; ...`, `DB =
Cy::DB`, `rescue DB::Error => e`) rescued it on 2026.11.04.7026, so it
does not reproduce the whole-framework case. It belongs with R (an arm
matched by name instead of by class), and the framework spells a rescued
class from the top.

## Build time, measured on 2026-11-12

Measured for the development flow of an application
([performance-next.md](performance-next.md), "The development flow"):
CyberTrain 34c9b7e, Spinel 2026.11.04.7026, a 4-core x86-64 Linux VM
(Ubuntu 24.04, gcc 13.3). Nothing here is a wrong result. It is the time a
developer waits after each edit, and most of it is not CyberTrain's to
remove. The figures are those of that build and have not been taken again on
the pin 2026.12.21.20494. The spin sections below say what was read of the
pin's `tools/spin.rb`, `src/main.c` and `docs/spin.md` (read: nothing was
compiled).

### The analysis grows faster than the program

`spinel bin/blog.rb -c --timing` for examples/blog's application, at
commits of one week (four compiles at a time on the four cores, so the
absolute figures are about a third above a compile alone; a compile alone
at 34c9b7e, for a scaffolded application of 2,690 methods, is 44.2 s of
analysis):

| CyberTrain | Framework lines | Methods compiled | `phase=analysis` | `analysis_fixpoint` | per method |
| --- | --: | --: | --: | --: | --: |
| 3ec9cc0 (2026-11-05) | 34,246 | 1,272 | 14.6 s | 8.2 s, 16 rounds | 11 ms |
| 27335c5 (2026-11-06) | 42,667 | 1,701 | 21.5 s | 12.4 s, 14 rounds | 13 ms |
| bfd0d3a (2026-11-07) | 49,302 | 2,034 | 36.1 s | 20.5 s, 14 rounds | 18 ms |
| 414f594 (2026-11-10) | 56,284 | 2,330 | 41.4 s | 23.1 s, 14 rounds | 18 ms |
| 72104d7 (2026-11-11) | 65,185 | 2,840 | 59.7 s | 33.7 s, 16 rounds | 21 ms |
| 34c9b7e (2026-11-12) | 66,880 | 2,902 | 61.4 s | 35.7 s, 16 rounds | 21 ms |

2.3 times the methods, 4.2 times the analysis: an exponent of about 1.7.
The round count did not move, so each round's cost per method did.

Where the 44.2 s of the compile alone go (`--timing`):
`analysis_fixpoint` 24.8 s in 16 rounds, `an_cls_facts` 5.5 s,
`an_storage` 3.2 s, `analysis_renarrow` 2.9 s, `an_desugar_register`
2.2 s, `an_method_backstops` 1.6 s, `an_nullable_returns` 1.4 s,
`an_class_structure` 1.3 s. Inside the fixpoint: `infer_write_types`
4.1 s (33 calls, 28 with a change), `infer_return_types` 3.4 s (22, 13),
`narrow_object_arrays` 3.0 s (22, 4), `infer_param_types_settle` 2.1 s
(22, 13), `infer_block_params` 1.9 s (29, 13), `infer_ivar_types` 1.0 s
(29, 16); the other 151 passes are under 0.6 s each and 8.9 s together.
163 stack samples of three compiles (gdb, one every quarter second) say
the same and name no single function: 90 in `an_phase_infer_fixpoint`
(74 of them with `infer_type` on the stack, 41 with `infer_call`), 18 in
`cf_solve`, 12 in `an_phase_storage`; the commonest leaf, `nt_str`, has
17.

What it costs: the edit loop's rebuild is `spin build NAME --
--incremental`, and of its 53 s the analysis is 44.2 s, the C generation
3.6 s, compiling 2 of 81 units and linking 3.1 s. Every test file of an
application is the same program again, 52 to 56 s.

What would fix it, for Spinel to judge:

- **A round that visits what changed.** `narrow_object_arrays` walks the
  program 22 times and changes something 4 times; the 150 small passes
  run in every round, a third of the fixpoint between them. A worklist of the scopes whose inputs changed in
  the last round would make rounds 3 to 16 cheap.
- **Analysis kept between builds.** An edit to one controller's method
  leaves the framework's 2,600 methods as they were. `--incremental`
  reuses the objects of unchanged C; nothing reuses the types that
  produced it.
- **Pruning before the fixpoint.** A program that requires the framework
  and calls a corner of it pays for all of it: `bin/db.rb` (migrations
  only) analyses for 48 s with `require "cybertrain"` and for 8 s with
  the two files it needs, which it cannot require because the
  application's config file may name anything.

What CyberTrain does today: an application can leave the subsystems it
does not use out of its program (`require "cybertrain/core"` and a line per
subsystem, what `cybertrain new` writes; cybertrain/core.rb). That is
pruning by hand. Whether the analysis of the pin grows as it did on
2026.11.04.7026 has not been measured, and no Spinel change to the
fixpoint was looked up.

### spin: every executable is stale when any Ruby file is newer

`spin build`, `run` and `test` reuse a binary only when no `*.rb` of the
package (and of a path dependency) is newer than it. Touched in a new
application, then `spin build` on each of its three executables (measured on
2026.11.04.7026):

| Touched | `gen` | `db` | the application |
| --- | --- | --- | --- |
| `app/controllers/articles_controller.rb` | rebuilt | rebuilt | rebuilt |
| `app/models/article.rb`, `config/app.rb`, `config/routes.rb` | rebuilt | rebuilt | rebuilt |
| `db/schema.rb`, a file of `db/migrate/`, `gen/routes.rb`, `bin/db.rb` | rebuilt | rebuilt | rebuilt |
| a view, `README.md`, the SQLite file, `test/.keep` | up to date | up to date | up to date |

`bin/gen.rb` requires the routes and the schema; a controller cannot
reach its binary. So an edit to a controller costs the next `spin run
gen` 38 s (18 s when its C is split, below) and the next `spin run db`
72 s for binaries identical to the ones on disk, and a program that writes a Ruby file (the migrator writes
`db/schema.rb`, the generator writes `gen/`) makes itself stale.

- Status on the pin (read): `newest_mtime` in tools/spin.rb takes every
  `.rb`, `.rbs`, `.c`, `.h` and `spin.toml` of the package and of its path
  dependencies, and leaves out `build/`, `vendor/`, dot-directories and,
  for an executable, `test/` (6885b32279, tested by the testedit case of
  tools/spin_e2e.sh). A controller or a file `gen` writes still makes
  every executable stale. Upstream: open for the rest.
- What would fix it: the compiler knows the files a program was compiled
  from. A list of them beside the binary (a depfile, as `spin flags
  --deps` already gives for the toolchain) would let spin compare those
  and no others.
- What CyberTrain does today: `Dev::Rebuilder` compiles `bin/gen.rb` to C
  and compares it with the C of the binary on disk before it lets spin
  rebuild gen (cybertrain/dev/rebuilder.rb); `DB::CLI` leaves alone a
  `db/schema.rb` that already holds the dump (cybertrain/db/cli.rb); the
  CLI builds gen and db with `SPIN_DEBUG=1`, which makes the needless
  compile cheaper, not rarer;
  and `cybertrain db` lists the files each tool is compiled from by
  following its requires, records the list beside the binary and runs the
  binary itself while none of them changed (`CLI::ToolBinary`;
  docs/design.md D12), so a `db status` after a `db migrate` does not
  compile gen and db again for a status line.

### spin: no build flags per executable, and a unit just under 4 MiB is one compile

`bin/gen.rb` compiles to 4.15 MB of C (2.39 MB with `--no-line-map`) when
the framework is checked out at `/home/user/CyberTrain`: 44 KB under the
4 MiB at which spinel splits a unit, so one C compiler process runs over
it at `-O2`. The 23,816 `#line` directives each carry a path, so the
same program with the framework at a path of 88 characters is 5.6 MB,
is split in four, and builds in less than half the time:

| `spinel bin/gen.rb` | Total | Analysis | C compiler |
| --- | --: | --: | --: |
| as `spin run gen` builds it, 4.15 MB of C | 38.1 s | 4.5 s | 32.9 s |
| as `spin run gen` builds it, 5.6 MB of C (four parts) | 17.9 s | 4.4 s | 12.9 s |
| the 4.15 MB with `--jobs=4` | 16.9 s | 4.1 s | 12.2 s |
| the 4.15 MB with `-O 1` | 25.0 s | 4.9 s | 19.5 s |
| the 4.15 MB with `-O 0` | 11.5 s | 4.8 s | 6.1 s |

So the directory a framework is installed in decides whether a tool
takes 38 s or 18 s to build.

gen runs for 6 ms, so its optimisation level buys nothing. `spin run`
passes nothing to spinel, `spin build gen -- -O 0` is never up to date,
and spin.toml has no place for an executable's flags; `SPIN_DEBUG=1` is
the one switch spin remembers (`build/bin/.gen.mode`), and it is an
environment variable every caller must set.

Status on the pin (read): `SPLIT_AUTO_BYTES` in src/main.c is still 4 MiB
and is compared with the size of the generated C file, `#line` directives
included (src/main.c, line 1063), so the threshold of the table above is
unchanged. spin passes `--jobs=1` to each test compile when the stale tests
fill the cores (tools/spin.rb), and a mode stamp `.NAME.mode` is still
kept. docs/spin.md and `warn_unread_manifest_keys` show no per-executable
flags in spin.toml; `[build] spinel-flags` is named there as a key spin
does not read. The table was not measured again.

- What would fix it: flags per executable in spin.toml (`[bin.gen]
  opt = 0`), and a split threshold that follows the cores and counts the
  C without its `#line` directives (a unit of 1 MB or more when `--jobs`
  would use more than one).
- What CyberTrain does today: `SPIN_DEBUG=1 spin run gen` and `... run
  db` wherever the CLI and the rebuilder run them
  (`Cybertrain::Shell::TOOL_SPIN`).

### spin: two `spin test` at once in one package

`spin test test/articles.rb` and `spin test test/comments.rb` started
together in a copy of examples/blog (2026.11.04.7026): one ends "FAIL
articles.rb (build failed)", the other passes, in 99 s; one after the
other they pass in 112 s. `spin test` with both files built them one after
the other (`user` 4 min 51 s of 1 min 52 s: the C compiler is parallel,
the analysis is not).

- Status on the pin (read): tools/spin.rb compiles the stale test programs
  of one `spin test` at the same time (`xargs -P` over the cores, #3202),
  and each command script carries the process id. The list of those
  scripts, `build/test/.compile-cmds` (`build/test-flags/` when flags
  follow `--`), has one name for every `spin test` of the package. Whether two `spin test` at once still fail was not run.
- What would fix it: build paths that two spin processes do not share.
- What CyberTrain does today: nothing; phase 5a's `cybertrain test` puts
  an application's tests in one program, which is one analysis instead
  of one per file.

## Written up on 2026-11-13

What the inventory of 2026-11-13 added: eight items that had only been a
rule in spikes/NOTES.md, a line of performance-next.md or a comment in
the code, and the small programs behind its "probe passes" (a program of
a few lines, of a rule's shape, that printed CRuby's result). The programs
were run on 2026.11.04.7026, Linux x86_64, `spinel prog.rb -o prog` with
gcc 13.3.0, beside CRuby 3.3.6. The status lines below were read against
the pin 2026.12.21.20494 and matz/spinel master a67486ba6e (2026-12-22):
the fixing commit and its test are in the checkout, nothing was compiled
on the pin.

### AA. A method that holds a block allocates its closure cells on entry

performance-next.md, candidate 9. For every local a block captures, the
generated C of the enclosing method allocates a heap cell at the top of
the function, before any branch, so a call that never reaches the block
pays for it. `Interpreter#eval_expr` held one block, in its Hash-literal
case, that captured `n`, `env` and `hash`: three cells for each of the 175
expressions an article page evaluates, though the page has no Hash
literal.

- Status: fixed upstream, workaround still in place; read. matz/spinel#12745 (30bed73e0f, test/closure_cells_at_capture.rb
  and test/run_scale/closure_cells_in_branch.rb) makes a method's closure
  cells where the closure is built, and follows #11802 (266c08b515,
  test/closure_cells_after_guards.rb) and #11861 (0a9f97606e), both sent
  from this project for part of the item. All are in the pin. A cell is still made on entry when the method uses it some
  other way, holds a rescue's setjmp, or fills a capture inside an
  expression that uses it elsewhere. The framework's cell counts were not
  measured on the pin.
- Not reduced.
- Today: a block that captures locals is written as a `while` loop in
  cybertrain/i18n.rb, cybertrain/template/helpers.rb and
  cybertrain/template/interpreter.rb.
- Asked of Spinel: allocate a cell where the block is created, or at the
  first branch that can reach it. Merged as matz/spinel#12745 (merge
  35cadee37f), with the exceptions above.

### AB. A foreign call holds its OS worker, with or without `blocking: true`

Rule 80, from saeki-mototsune/CyberTrain#134. A green thread inside an
`ffi_func` keeps its OS thread until the C function returns, so at one
worker nothing else runs:

```ruby
module Nap
  ffi_source <<~C
    #include <time.h>
    #include <errno.h>
    int probe_nap(int ms) {
      struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
      while (nanosleep(&ts, &ts) == -1 && errno == EINTR) {}
      return 0;
    }
  C
  ffi_func :probe_nap, [:int], :int, blocking: true
end
def napper = Thread.new { Nap.probe_nap(600) }
t0 = Time.now.to_f
n = napper
ticks = 0
while Time.now.to_f - t0 < 0.5
  sleep 0.05
  ticks += 1
end
n.join
puts "ticks=#{ticks}"
```

On 2026.11.04.7026 (run) it printed `ticks=1` with `SPINEL_WORKERS=1` and
`ticks=10` with `SPINEL_WORKERS=2`, the same with and without
`blocking: true`.

- Status: documented upstream, workaround still in place; read. Spinel
  documents this as how `blocking: true` works:
  docs/FFI.md says the worker's other green threads wait while the call
  runs C, and that `offload: true` runs the function on a pool thread
  while the caller waits as for I/O (matz/spinel#11803, from this project,
  and #11857; both in the pin). The first ask, another OS thread taking
  the worker's run queue, is not done. #12657 (f900d00a4e) hands only
  threads not yet started back to the global queue, so it does not move a
  thread that has already run on the worker. #12712 (7374122d89) runs
  `Socket.getaddrinfo` on an offload thread. All are in the pin. Run on
  2026-12-22 (the top of this document): rechecks/2026.11.15.7033/r80_ffi_blocking.rb
  and r80_ffi_none.rb print `ticks=1` at `SPINEL_WORKERS=1` in three runs
  of three and `ticks=10` at 2, and r80_ffi_offload.rb prints `ticks=10`
  at both; other threads ran through a 1.5 s `Socket.getaddrinfo` at
  `SPINEL_WORKERS=1`. With the framework built on 2026.12.21.20492, an
  aggregate, `CREATE TABLE ... AS` and `VACUUM INTO` left other threads
  running at `SPINEL_WORKERS=1`, and a read whose later rows are slow
  stopped them: a read's steps after the first are plain calls (rule 80).
- What it costs: a SQLite call that waits (a lock, a long query, a
  `VACUUM`) stalls every request of a one-worker server for as long.
- Today: the SQLite calls that can wait for a lock (`sqlite3_prepare_v2`,
  `cybertrain_sqlite_prepare_at`, `sqlite3_exec`,
  `cybertrain_sqlite_step_waiting`) are declared `offload: true` in
  cybertrain/db/sqlite_ffi.rb, and the busy handler waits in C on that
  thread; on a WAL connection it gives the pool thread back after 1 ms of
  one call and the Connection calls again (BD). The wake byte an
  offloaded call left in a reused pipe (BB) is drained in the pin by
  matz/spinel#12929 (lib/sp_sched.c, test/ffi_offload_wake_byte.rb).
- Asked of Spinel: around a `blocking: true` call, let another OS thread
  take over the worker's run queue (what Go's runtime does around a
  system call).

### AC. `URI.decode_www_form_component` is quadratic on non-ASCII text

Rule 49. One raw non-ASCII character makes the decode of everything after
it quadratic:

```ruby
require "uri"
def ms(n)
  s = "é" + ("a" * n)
  t = Time.now.to_f
  URI.decode_www_form_component(s)
  ((Time.now.to_f - t) * 1000).round
end
puts "#{ms(50_000)} #{ms(100_000)} #{ms(200_000)}"
```

CRuby prints `1 1 1`; on 2026.11.04.7026 (run) the compiled program took
four times the time for twice the text, which fits a decoder that indexes
a UTF-8 String by character at each step.

- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r49_decode.rb prints CRuby's result and decodes
  in 1, 2 and 4 ms. Fixed by matz/spinel#11786 (merge 173c9378f0, test/uri_decode_non_ascii.rb), sent
  from this project, in the pin; it decodes by byte and
  covers `decode_uri_component` and `decode_www_form` too. The test holds
  the decoded result of "é" followed by 400,000 "a", not the linear time.
- Today: `Query.decode` in spinel-http (rule 49) copies the text between
  escapes with `byteslice` and hands the library only the `%XX` runs.

### AD. `String#byteindex` accepts an offset inside a character

Rule 52.

```ruby
begin
  p "a=1&\x81b=2".byteindex("b", 4)
rescue IndexError
  puts "IndexError"
end
```

CRuby prints `IndexError` ("offset 4 does not land on character
boundary"); on 2026.11.04.7026 (run) the compiled program printed `5`.

- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r52_byteindex.rb, rechecks/differing/invalid_utf8.rb
  and rechecks/invalid_utf8_shapes.rb print CRuby's result. Fixed by
  matz/spinel#11787 (merge 84aa303b1a,
  test/string_byteindex_char_boundary.rb, which holds this program's
  `byteindex` line), sent from this project, in the pin.
- Today: request text is validated once with `valid_encoding?`
  (`Query.utf8!` in spinel-http, rule 52), which agrees on both runtimes,
  and nothing rescues `IndexError`.

### AE. `Class#superclass` on a package's exception class is NoMethodError

Rule 54, the half that still fails.

```ruby
require "json"
begin
  JSON.parse("{")
rescue JSON::ParserError => e
  puts e.class.superclass.name
end
```

CRuby prints `JSON::JSONError`; on 2026.11.04.7026 (run) the compiled
program raised `undefined method 'superclass' for module
JSON::ParserError (NoMethodError)`. For a class the program defines, the
chain is CRuby's (spikes/rechecks/exception_shapes.rb).

- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r54_superclass.rb, and rechecks/exception_shapes.rb
  and rescue_shapes.rb, print CRuby's result. No upstream commit or test was
  found that makes `superclass` answer for a package's exception class. The
  nearest are 7d36f11960 (test/class_of_builtin_value_ancestry.rb, not about
  exception classes) and test/json_error_hierarchy.rb, which checks
  `ancestors`.
- Today: a client fault is recognised by its full class name in
  `ClientError::CLIENT_FAULTS` (spinel-http), never by walking ancestors,
  and script/check-client-faults guards the list (rules 47, 53, 54).
- Asked of Spinel: answer `superclass` for a package's exception classes
  as for the program's own (the message calls the class a module).
- Not reported upstream.

### AF. `Float#round(n)` on a Float narrowed by a `case` rounds the binary product

Rule 100.

```ruby
def round_scale(v, scale)
  f = case v
      when Float then v
      when String then v.to_f
      else 0.0
      end
  f.round(scale).to_f
end
x = "1.005".to_f
puts x.round(2)
puts round_scale(x, 2)
puts round_scale("0.285", 2)
```

CRuby prints `1.01`, `1.01` and `0.29`. On 2026.11.04.7026 (run) the
compiled program printed `1.01`, `1.0` and `0.28`: through the value the
`case` produced, the call went to the runtime's polymorphic rounding,
which multiplies, rounds and stops, where CRuby corrects a tie that the
binary product fell short of (1.005 * 100 is 100.49999999999999).

- Status: passes (run), workaround still in place:
  rechecks/2026.11.15.7033/r100_float_round.rb prints CRuby's result. Fixed
  by matz/spinel#11770 (merge 8cceb08f6e, test/float_round_n_boxed_tie.rb,
  which has this shape and expects `1.01`, `1.01` and `0.29`), sent from
  this project, in the pin.
- Today: a stored decimal is rounded on the digits of `Float#to_s`
  (`Cast.round_digits`), and `NumberHelper` formats from the same digits
  (rule 100).

### AG. `TCPServer.new` on a port in use raises `Errno::ECONNREFUSED`

```ruby
require "socket"
a = TCPServer.new("127.0.0.1", 0)
port = a.addr[1]
begin
  TCPServer.new("127.0.0.1", port)
  puts "bound twice"
rescue SystemCallError => e
  puts e.class.name
end
```

CRuby prints `Errno::EADDRINUSE`, with the message `Address already in
use - bind(2) for "127.0.0.1" port N`; on 2026.11.04.7026 (run) the
compiled program printed `Errno::ECONNREFUSED`, message `Connection
refused`.

- Status: passes (run), workaround still in place: the program above
  prints `Errno::EADDRINUSE`; a privileged port was not tried. Fixed
  upstream without a report by 69fb73d001
  "TCPServer.new on a port in use raises Errno::EADDRINUSE", a commit on
  master with no pull request of its own (test/tcp_server_port_in_use.rb,
  which expects `Errno::EADDRINUSE` and a refused connect still
  `ECONNREFUSED`); it is in the pin. Its message says the listen helper
  keeps the errno of the failing `bind` or `listen` and raises its class
  for `EADDRINUSE`, `EADDRNOTAVAIL` and `EACCES`, but a port below 1024
  bound without root has no upstream test.
- Today: `Server#bind_listener` in spinel-http rescues both spellings and
  raises `PortInUse`; `privileged_denied?` decides between "in use" and
  "needs root" from the port number and the user.

### AH. `JSON.generate` writes a Float in another form than CRuby's

```ruby
require "json"
puts JSON.generate({ "small" => 1.0e-8, "big" => 1.0e20 })
```

CRuby 3.3.6 prints `{"small":1.0e-08,"big":1.0e+20}`; on
2026.11.04.7026 (run) the compiled program printed
`{"small":0.00000001,"big":1e+20}`. `Float#to_s` agrees on both
(`1.0e-08`, `1.0e+20`). Both outputs are valid JSON for the same numbers.

- Status: not a Spinel behaviour; read. 6975e5797a (PR #7796, test
  packages/json/test/json_float_format.rb) makes `JSON.generate` format a
  Float by the json generator's own rules, deliberately, where CRuby
  3.3.6's json writes `Float#to_s`'s form, and 8a49369b1e (PR #13195, test
  packages/json/test/json_float_grisu_digits.rb) adds the generator's
  digits; both are in the pin. The program above was not run on the pin.
- Nothing in CyberTrain works around it; a test that compares JSON text
  of such Floats can differ between the runtimes. Not reported upstream.

### The programs behind "probe passes (2026-11-13)"

Each printed the same under CRuby 3.3.6 and compiled by 2026.11.04.7026
(run). Those saved in spikes/rechecks/ printed CRuby's output again in the
run of 2026-12-22 (the top of this document). They
are small programs of the shape, written for the inventory of 2026-11-13; where the
rule was seen only in a larger program, a pass does not show the cause
is gone, and no workaround was removed.

| Rule or comment | The program, in short | Both print |
| --- | --- | --- |
| Rule 3 | `class Base; def run = hook.to_s; end`, `hook` defined only on `Sub < Base`, `Sub.new.run` | `sub` |
| Rule 19 | One `@io.puts(line)` site, given a StringIO by one `Lg.new` and `STDOUT` by another | both lines |
| Rule 20 | At `SPINEL_WORKERS=1`: one thread in a bare `readpartial` on a socket whose peer closes after 1 s, the main thread counting 0.05 s sleeps for 0.8 s | the reader waited 0.9 s or more, and main counted 10 or more |
| Rule 21 | `Thread.new(TCPSocket.new(host, port)) { \|c\| c.wait_readable(2); c.readpartial(10) }` | `hi` |
| Rule 30 | `head(status = 200)` called directly with 201, and with `:forbidden` only from a stored block | `201`, `403` |
| Rule 33 | `JSON.parse("{")` under `rescue StandardError => e` | `rescued JSON::ParserError` |
| Rule 44 | `each_item { \|i\| return "found #{i}" }` in a method, and a `return` from the block of a yielding method that has a `rescue` | `found 1`, `returned early` |
| Rule 45 | A yielding method with `rescue => e`, called from a block nested in another block, once returning and once raising | `["ok", "rolled back: boom"]` |
| Rule 50 | A re-entrant yielding method with `rescue` and `ensure @flag = true unless completed`, nested, the inner block raising | `false` |
| Rule 55 | `p0["id"] << "2"` through a reader over a Hash ivar, `h["k"] << "b"`, `a[0] << "y"` | `12`, `ab`, `xy` |
| Rule 60 | `"#{body}"` and `"x#{body}y"` with `body = "ab\x00cd".b`, their `bytesize` | `5`, `7` |
| Rule 67 | A yielding method called on an element of `[Conn.new, 1]` | `7` |
| Rule 68 | `with { \|c\| c + i }` (a `&block` method calling `block.call`) inside `3.times do \|i\|` inside another block | `[10, 11, 12]` |
| Rule 69 | A block taken as `&block` and passed as a Proc through two more methods before `blk.call(Conn.new)`, calling a method on its parameter | `3` |
| Rule 72 | `File.open` of a missing path under `rescue SystemCallError => e`: its class name and message; `Errno::ENOENT::Errno` | `Errno::ENOENT`, CRuby's message, `2` |
| Rule 99 | `dup` of an object with an Array ivar, then an append through the copy; a class with `initialize_copy` | `2 2 0 5`, `1 2` |
| `Dir.mkdir` mode | `Dir.mkdir(path, 0o700)` under a 022 umask, then `File.stat(path).mode & 0o777` | `700` |
| `loop do` | A `raise Rejected.new(413, "too large")` and a `return "ok"` inside `begin` / `rescue` inside `loop do`; the rescue returns `e.status` and `e.message` | `rejected 413 too large`, `ok` |
| Interpolation and `to_s` | `"#{a}"` for an object with `def to_s = "custom"`, typed and boxed | `custom` twice |
| Nested `instance_eval` | `m.instance_eval do res(:x) { res :y } end` | `res x`, `res y` |
| A method named `new` | `class C; def new = "new action #{@x}"; end`, `C.new(1).new` | `new action 1` |
| Regexp in a collection | `[/a/, /z/].each { \|r\| n += 1 if "abc" =~ r }` | `1` |
| `STDOUT.flush` as a value | A method ending in `STDOUT.flush`, its value tested with `nil?` | `false` |
| `key?` beside a user class's | `h.key?(k)` on an element of `[{ "x" => 1 }, Errs.new, 3]`, `Errs` defining `key?` | `true`, `true` |
| A splat into `File.join` | `def here(*parts) = File.join("/base", *parts)` | `/base/a/b` |
| An append through a parameter | `emit(src)` appending two lines to its parameter, then `src << "tail\n"` in the caller | all four lines |
| Unpadded Base64 | `Base64.urlsafe_decode64("YQ")`, `("YWI")` | `"a"`, `"ab"` |
| An Integer multiplied in a loop | `usec *= 10` six times in a `while` | `1000000` |

Two more were run and say nothing: a deep recursion meant to overflow the
stack (rule 46) returned normally when compiled, the C compiler having
turned it into a loop; and rule 2's `instance_exec(&stored)` was refused
on that build ("unsupported call: ... (CallNode `instance_exec`)"). The
pin's docs/limitations.md (the `binding` row) documents that an
`instance_exec` of a block the compiler cannot trace raises
NotImplementedError where the block reads `self`. Run on 2026-12-22,
rechecks/2026.11.15.7033/r02_instance_exec_stored.rb compiles and prints
`7`, but an instance variable in such a block reads nil (BE).

## Found in phase 4b of the Rails-gap programme (2026-11-11)

The i18n and authentication part of the web-layer work (docs/design.md
D79) ran four checks before any code was written (spikes/phase4b/); this
was found while measuring the second.

### AI. A large Hash literal constant takes cc 13 s

Status: passes (run), workaround still in place: on 2026-12-22
spikes/phase4b/locale_hash.rb compiled in 3.1 s and locale_hash_split.rb
in 6.6 s (the top of this document), so the split costs time there; it was
not measured in an application. Two upstream changes build large literals from static tables, and both are
in the pin: 5133dc2769 (poly-kind literals, test/static_literal_table.rb)
and 479e552fad, merged as matz/spinel#14760 (typed literals of 256 rows or
more, test/typed_literal_static_table.rb). In src/codegen_expr.c at
2026.12.21.20494, `lit_scalar` takes a String leaf only when
`repr_frozen_literal` (src/repr.c) says it is frozen, and src/spinel_parse.c
marks every String literal frozen in every file, so by reading, the
Strings of spikes/phase4b/locale_hash.rb qualify. The test has
String=>Integer and Integer=>String Hashes but no String=>String one, and
which path the run's compile took was not looked at.

A module with a frozen Hash literal constant of 1,980 String pairs
(`TEXTS = { "en.section_00.key_00" => "Value 0 plain", ... }.freeze`)
took 12.5 to 15.2 s to build on a 4-vCPU cloud machine, measured on
2026.11.04.7026. `spinel --timing` put 13.2 s in cc_total and under 0.1 s
in the analysis and C generation: the literal is written into the
program's main body as 1,980 inlined `sp_StrStrHash_set` calls, a single
function that cc at -O2 is slow to optimise. A `case` over the same keys
built in 4.5 to 4.7 s, and the same Hash filled by 40 methods of 50
`h["k"] = "v"` stores in 4.7 to 5.4 s. Lookups in the two Hash forms were
equally fast (34 to 53 ns).

- What CyberTrain does with it: gen/locales.rb and
  cybertrain/locales/bundled.rb fill their Hash through
  `fill_<kind>_NN(h)` methods of at most 50 keys
  (cybertrain/generator/locales_emitter.rb, `FILL_SIZE`; spikes/NOTES.md
  rule 101).
- What is asked of Spinel: build a large constant Hash literal of String
  pairs from a static table, or emit its stores into helper functions of
  bounded size.
- Reproduced by spikes/phase4b/locale_hash.rb (written by make_keys.rb);
  not reported upstream.

### What the rest of phase 4b met (no new item)

The tasks after the spike (the YAML reader, `I18n`, translated helpers and
validation messages, tokens, mail, the authentication generator's
additions and examples/blog in two languages) added no item. The known
rules shaped the code in four places:

- One return type per method name (spikes/NOTES.md rule 34): WebSocket's
  private `Frame#clear_message` sits beside the generated
  `PasswordsMailer.reset`, which answers a `MailMessage`; the
  confirmation mailer's method is `confirmation_instructions` because
  `User#confirm` answers a Boolean; `MailMessage`'s readers are
  `mail_to`, `mail_subject` and the like.
- A concern's `class_methods` are defined by gen after the controllers
  that call them (rules 92 and 93), so `allow_unauthenticated_access`,
  which a controller's class body calls, is a framework method of
  `Cybertrain::Controller` rather than the concern's.
- No stored block through a base-class receiver (rule 88): the generated
  `rate_limit` lines name their `with:` and `by:` methods.
- Byte scanners read through a fresh local (rule 62).

One finding was CRuby's, not Spinel's: under a C locale `File.read`
answers US-ASCII text, which the authentication generator's diff
compares with generated UTF-8 through `LineDiff.as_utf8`
(cybertrain/cli/line_diff.rb).

## Found in phase 5a of the Rails-gap programme (2026-11-12)

Phase 5a (docs/design.md D81 to D84) ran six checks against
2026.11.04.7026 before the code (spikes/phase5/; each program's header
holds its command, output and verdict), and the work after them met the
rest. Six items are new: AJ to AM from the spike and that work
(spikes/NOTES.md rules 104, 107 and 108, and the measurement behind AK),
and AN and AO, found on 2026-11-13 (rules 109 and 110).

### AJ. `Class#superclass` on Ruby's own exception classes is NoMethodError

Rule 104; AE's failure, on the core classes as well. It takes a package
in the program:

```ruby
require "json"
begin
  raise "boom"
rescue RuntimeError => e
  puts e.class.superclass.name
end
```

CRuby prints `StandardError`; a program compiled by a build without the
fix raises `undefined method 'superclass' for module RuntimeError
(NoMethodError)`. In such a program the class of a rescued built-in
exception (`RuntimeError`, `ArgumentError`, `KeyError`, `Errno::ENOENT`,
`JSON::ParserError`) answers its qualified `Class#name` but no
`superclass`, while a class the program defines answers the whole chain.
AJ and AE are one defect, and one report.

- Status: fixed upstream, workaround still in place. matz/spinel#11443
  (7d36f11960, test/class_of_builtin_value_ancestry.rb, which rescues a
  built-in exception in a program that defines modules and prints
  `e.class.superclass`) is in 2026.12.21.20494. Run: the rule 104
  programs of spikes/rechecks/2026.11.15.7033/ and
  spikes/rechecks/builtin_superclass_*.rb print CRuby's result, so the
  state is passes (run), workaround still in place.
- Today: `assert_raises(Class)` and `rescue_from` walk a raised
  exception's ancestry by name and, at the first built-in class, read the
  rest from a table of parents checked against CRuby 3.3
  (`ExceptionLineage::BUILTIN_PARENTS`, every `Errno::` class by its
  prefix); a built-in class outside the table fails the assertion by
  name, and its `rescue_from` chain ends at StandardError.
- spikes/phase5/assert_raises.rb records the workaround (the parents
  table) and prints what CRuby prints; the program above is the
  reproduction. Not reported upstream.

### AK. The C of a very large program needs more memory to compile than its front end

A phase 5a spike (spikes/phase5/bundle_suite.sh) bundled 196 of the
framework's test programs (61,000 lines of Ruby) into one. Spinel's front end, every rule included, passed in about
6.5 minutes at about 1.65 GB resident and wrote 87.6 MB of C (1.17 million
lines). Compiling that C at the default -O2, split into units compiled in
parallel, ran for about 21 minutes and was killed by the memory cgroup's
OOM killer at a peak of 9.7 GB for the build's processes together (one
cc1 at 4.6 GB), on a 16 GB machine shared with other builds (2026-11-12), on 2026.11.04.7026.
An application's test program is far smaller (the blog's: about 527 s,
a 10.2 MB binary).

- Today: the framework's suite stays one program per file (design D34,
  D83); only applications bundle their tests (`cybertrain test`).
- Status: upstream unknown: no Spinel commit or document about the C
  compiler's memory on a very large program was found, and it was not measured on
  2026.12.21.20494. Read, not run.
- A possible upstream change: smaller C units for a large program, or a
  lower optimisation level for the largest functions.
- Measured with spikes/phase5/bundle_suite.sh; not reported upstream.

### AL. `spin run gen` rebuilds the generator when a test file changes

Rule 108. spin's freshness check for an application's `build/bin/gen`
counts every `.rb` file under the package, `test/**` and gen's own
outputs (`gen/tests.rb`) included: identical inputs print "build gen (up
to date)", and one rewritten `gen/tests.rb` costs a full rebuild of about
55 s on the next run.

- Status: fixed. 6885b32279 leaves a project's `test/` out of an
  executable's inputs (tools/spin_e2e.sh, case `testedit`), and since
  matz/spinel#18235 `spin build` compares the files the program loads, by
  the compiler's load graph, when some `.rb` file is newer than the binary.
- Today: `run_tool` (cybertrain/cli/build.rb) runs `build/bin/gen` as it is when
  `ToolBinary.fresh?` (cybertrain/cli/tool_binary.rb) says it matches its
  recorded inputs (`bin/gen.rb` and every file its requires reach), which
  does not depend on spin's check.
- A possible upstream change (to spin): a package's build inputs
  declared, or followed through `require`, rather than every `.rb` in the
  tree.

### AM. A release build has no backtrace

Rule 107. A release build's `e.backtrace` is the raise point's frame
alone, stored as static data and formatted only when `#backtrace` is read;
a builtin's raise other than a few answers `[]`. A full backtrace needs
`--debug`, or `-g` at -O0 or -O1.

- Status: documented upstream as a limitation (docs/limitations.md,
  `Exception#backtrace` / `Kernel#caller`; 0bfa57e3a2, which names the
  raise point's frame, is in 2026.12.21.20494). Run, from a small
  program (not spikes/phase5/backtrace.rb): a release build keeps the
  frame that raised (`file:line:in 'Class#method'`, a `Hash#fetch` error's
  included) and has none for a builtin's own error (`nil.foo`,
  `Array#fetch`, `Integer()`); design.md D163.
- Today: a failing test is named by the line of its `test` call, not of
  the assertion; error reports carry the class, the message and where; the
  development error page shows the backtrace the build answers (design.md
  D163).
- Asked of Spinel: the frames above the raise point in a release build.
  docs/limitations.md answers it as a limitation: a release build keeps
  no frame stack, since every frame would need a pc-to-line table in
  every binary (#7658).
- Reproduced by spikes/phase5/backtrace.rb; not reported upstream.

### What the rest of phase 5a met (no new item)

- A call of an undefined instance method is refused at build only while
  no class defines the name; with `ZonedTime#month` in the program,
  `1.month` builds and raises `NoMethodError` when reached, as under CRuby
  (rule 105). Not a defect: rule 84's refusal by design has no
  instance-method counterpart to rely on.
- A Ruby-source `def self.now` on `Time` overrides the builtin at every
  call site, framework files included (spikes/phase5/time_now.rb), and
  methods named like builtin Time methods on another class leave a boxed
  Time working (rule 106).
- `rescue Exception => e` in a yielding method catches ScriptError and
  NotImplementedError as CRuby does; rule 47's `is_a?` half did not
  reproduce for its own example (its status row).
- One return type per name (rule 34) shaped `assert_raises` (it answers
  the message String) and the block assertions (nil); no stored block
  through a base class (rule 88) is why gen rewrites test classes into
  methods.

### AN. A parameter defaulting to nil that a caller gives a plain Time crashes the defaulted call

Rule 109 (2026-11-13).

```ruby
def stamp(expires: nil)
  return "none" if expires.nil?

  expires.year.to_s
end
STDOUT.sync = true
puts stamp
puts stamp(expires: Time.at(0))
```

CRuby prints `none` and `1970` (under `TZ=UTC`; `Time.at(0)` is local time);
the compiled program prints nothing and
dies with SIGSEGV (exit 139). The parameter is typed from its callers' values
as a plain `sp_Time *`, `expires.nil?` compiles to the constant false, and
the defaulted call passes NULL to `sp_time_year`. A positional default
crashes the same way; callers giving a String, or a value typed Time-or-nil,
work.

- Status: fixed upstream, workaround still in place. matz/spinel#11447
  (5e4acba267, test/nil_default_time_param.rb, which calls `def kw(t: nil)`
  with and without a Time) is in 2026.12.21.20494. Run:
  spikes/phase5/nil_default_time.rb prints CRuby's result, so the state is
  passes (run), workaround still in place.
- Today: `Cookies.serialize`'s `expires:` defaults to the sentinel
  `Cookies::NO_EXPIRES` (`Time.at(-1).utc`), tested for along with nil;
  the framework's callers pass `Cast.time_or_nil(...)`.
- Reproduced by spikes/phase5/nil_default_time.rb (and the workaround,
  nil_default_time_fixed.rb); not reported upstream.

### AO. A statement `case` on a plain Integer takes an earlier nullable case's temporary and does not compile

Rule 110 (2026-11-13).

```ruby
def esc(s)
  out = +""
  b = s.getbyte(0)
  case b
  when 38 then out << "amp"
  else out << "other"
  end
  out
end

def kind_of(s)
  return 1 if s.bytesize > 3

  0
end

def parse(s)
  out = +""
  k = kind_of(s)
  case k
  when 1 then out << "long"
  else out << "short"
  end
  out
end

puts esc("&x")
puts parse("abcd")
```

CRuby prints `amp` and `long`; Spinel's C does not compile: `'_o1'
undeclared`. `case b` (a nullable Integer) declares `sp_oint _o1` and
`sp_int _t1` and switches on `_o1.nil ? 0LL : _t1`; `case k` (a plain
Integer) declares only `sp_int _t1` but switches on the same expression.
The "nullable subject" mark is kept by temporary number across methods.
With the methods in the other order, or both cases as return values, it
compiles. In the framework it showed as two test programs failing to
build while a third, loading the same file, built.

- Status: fixed upstream, workaround still in place. matz/spinel#12334
  (5f9e81dfc, test/case_nilable_subject_next_method.rb) is in
  2026.12.21.20494. Run: spikes/phase5/case_nullable_temp.rb compiles and
  prints CRuby's result, so the state is passes (run), workaround still in
  place.
- Today: `HtmlReader.parse` uses an `if` chain; shared framework code
  avoids a statement `case` on any Integer, a `getbyte` value included
  (rule 110).
- Reproduced by spikes/phase5/case_nullable_temp.rb; not reported
  upstream.

## Found in phase 5b of the Rails-gap programme (2026-11-13)

Phase 5b, operations (logs, request ids and error reporting,
docs/design.md D86 and D88; spikes/phase5/thread_scope.rb and
logger_lock/ ran before the code) met two Spinel bugs, AP and AQ, both
reduced on 2026-11-14 with 2026.11.04.7026 (a2d06115, gcc 13.3.0, Linux
x86_64, `spinel prog.rb -o prog`, no flags) and run beside CRuby 3.3.6.
spikes/NOTES.md has them as rules 117 and 116, and the rest of what the
phase met as rules 113 to 115 and 118 to 120.

### AP. `pop(timeout:)` on a Queue that was put in an Array is `Array#pop`

Rule 117.

```ruby
inboxes = [Queue.new, Queue.new]
inboxes[1] << "hello"
got = inboxes[1].pop(timeout: 5)
puts got.inspect
```

CRuby prints `"hello"`; the compiled program raises `no implicit
conversion of Hash into Integer (TypeError)` and exits 1: the call is
compiled as `Array#pop(n)`, the keyword Hash taken as the count. Binding
the element to a local first (`q = inboxes[0]; q.pop(timeout: 5)`), or
passing it to a method that pops its parameter, raises the same. A Queue
that is never put in an Array pops as under CRuby, from a local and from a
method's parameter.

- Status: passes (run), workaround still in place:
  spikes/phase5/queue_in_array.rb prints CRuby's result. No upstream
  test holds an Array of Queues only: matz/spinel#11747 (9f3380e5a3, in
  the pin; test/queue_timeout_thread_arg.rb) fixes `pop(timeout:)` on a
  boxed Queue, its test's Array is the mixed `[q, 1, "s"]`, and that is
  not this shape.
- Today: a test that hands Queues to threads keeps each in its own local
  or constant and passes it as a parameter (test/logger_scope.rb's
  concurrent `tagged` test); the framework keeps no Queue in an Array.
- Asked of Spinel: type an Array literal of Queues as an Array of Queue,
  so its elements' `pop` is `Queue#pop`.
- Reproduced by spikes/phase5/queue_in_array.rb (its header has the
  variants); not reported upstream.

### AQ. Four threads writing one StringIO with no lock crash the program

Rule 116.

```ruby
require "stringio"
ENV["SPINEL_WORKERS"] = "4"
SINK = StringIO.new

def spawn_writer(io, n)
  Thread.new do
    i = 0
    while i < 2000
      io.write("t#{n} #{"x" * 300}\n")
      i += 1
    end
  end
end

threads = [spawn_writer(SINK, 0), spawn_writer(SINK, 1), spawn_writer(SINK, 2), spawn_writer(SINK, 3)]
threads.each { |t| t.join }
puts SINK.string.bytesize
```

CRuby prints `2432000`. Compiled on 2026.11.04.7026, four of five runs
aborted with `double free or corruption (!prev)` (exit 134) and one died
with SIGSEGV (exit 139), printing nothing; with `"1"` in place of `"4"` in
the program's second line it printed `2432000` in three runs out of three
(the line overrides the environment, so `SPINEL_WORKERS=1` on the command
line changes nothing). Under CRuby the GVL serializes the calls, so an
application ported from Ruby may rely on it without knowing.

- Status: fixed upstream, workaround still in place. matz/spinel#12783
  (a4a7c6c52, merged as 4a0610290) gives each StringIO a lock of its own
  around its writes, has `puts` of one value write the line and its
  newline under one lock, and revises docs/thread.md; its test is
  packages/stringio/test/stringio_threads_write.rb (four threads writing
  one StringIO at `SPINEL_WORKERS=4`), sent from this project with the
  fix. The commit is an ancestor of the pin 2026.12.21.20494. Run:
  spikes/phase5/stringio_threads.rb prints CRuby's result in six runs of
  six, so the state is passes (run), workaround still in place.
- Today: every Logger writes under one process-wide lock
  (`Logger::LOCK`), which covers a test's StringIO logger as well as
  STDOUT; the race test, test/logger_threads.rb, runs four workers, since
  at one it could not fail.
- Reproduced by spikes/phase5/stringio_threads.rb.

### What the rest of phase 5b met (no new item)

- A rescuing yielder with one `rescue` clause around `value = yield`
  works nested, through a forwarding block, and with `next`, `break` and
  `return` in its block as under CRuby (rule 113; `Cybertrain.error.handle`
  is written so).
- `sleep 0` does not switch green threads at one worker (rule 114;
  `sp_sleep` in lib/sp_cold.c at the pin returns at once for zero and
  parks only for a positive time, read), and a
  thread test whose handshake relies on the other thread not running yet
  passes under CRuby and fails compiled (rule 118): how tests are written,
  not defects.
- A `Mutex` held only for one write of a prebuilt line cost nothing
  measurable at two workers (rule 115), unlike item 7's lock on the
  request path; the measurement's limits are in the rule.
- A write to a frozen Array or Hash raises `FrozenError` compiled
  (rule 119).
- `spin test` reuses a test binary newer than its sources, so sources
  changed while it compiled leave a stale binary (rule 120; tools/spin.rb
  `cmd_test` at the pin, read; a cousin of AL).
- `refute_equal` in an application's test stops the build of the test
  program: no file of the test framework defines it (it offers
  `assert_not_equal`), so the call is refused at build as rule 105
  describes. A missing method of CyberTrain's, not a Spinel item.

## Found in the phase 5b follow-ups (2026-11-14)

The follow-ups of 2026-11-14 met one Spinel item, AR; spikes/NOTES.md has it as rule 122, and a form
that works as rule 121.

### AR. A require-shaped line inside a regex literal is read as a require

Rule 122. A test program that scanned source files for their requires
held this line:

```ruby
if (m = raw.match(/\A\s*require "cybertrain\/([\w\/]+)"/))
```

CRuby runs it. The Spinel build stopped with `spinel: cannot load such
file -- cybertrain\/([\w\/]+)`: the resolution of `require` took the text
inside the regex literal for a require of a literal path (test/gen_jobs.rb
before 0dac336). Reduced on 2026-11-15 on Spinel 2026.11.04.7026:

```ruby
r = /require "abc"/
puts r.source
```

CRuby prints `require "abc"`. `spinel --strict-require` (the flag spin
builds with) refuses it with `cannot load such file -- abc (require
"abc")`. Without the flag the build warns `'abc' is not available in
Spinel; the require is ignored and code using it will fail`, and the
program prints `nil`: the literal is gone, so a match against it fails
where CRuby's succeeds (spikes/rechecks/differing/require_in_regex.rb is
the framework's line in that form, and prints `no match`). That is a
wrong result behind a warning, not only a refused build. A String literal
holding the same kind of text (`'x require "abd" y'`) is left alone.

- Today: a program that looks for requires in text builds the keyword from
  pieces (`"req" + "uire \"cybertrain/"`) and matches with `start_with?`
  (test/gen_jobs.rb's `core_closure`).
- Asked of Spinel: resolve only `require` calls, not text that looks like
  one inside a literal.
- Status: passes (run), workaround still in place:
  spikes/rechecks/differing/require_in_regex.rb prints CRuby's result. In
  the pin 2026.12.21.20494 requires come from the parse tree's call nodes
  only (`sp_load_call`, src/spinel_parse.c; 1151b431d, an ancestor of the
  pin, removes the inline load model), and no upstream test holds a require
  inside a regex literal.
  test/gen_jobs.rb's keyword built from pieces stays (rule 122).
- Not reported upstream.

## Found in the clean-up of 2026-11-15

### AS. `ENV[name]` with a key held in a variable can answer the key

Rule 123. Seen in a program that requires part of the framework, and not
reduced:

```ruby
require "cybertrain/http/request"
require "cybertrain/config"

ENV["CYBERTRAIN_RECHECK_HOST"] = "0.0.0.0"
puts "set: " + Cybertrain::Config.env_or("CYBERTRAIN_RECHECK_HOST", "default")
puts "unset: " + Cybertrain::Config.env_or("CYBERTRAIN_RECHECK_UNSET", "default")
```

`Config.env_or(name, default)` is `configured = ENV[name] || ""`, then
`configured.empty? ? default : configured`. Compiled by 2026.11.04.7026
from the repository root (`spinel -I . prog.rb -O 0 -o prog`, no warning)
the program printed `set: CYBERTRAIN_RECHECK_HOST`, the variable's name,
and `unset: default`. The value was expected, `set: 0.0.0.0`; CRuby cannot
load those two files without the preview's FFI shim, so the comparison is
with the method's source. The program is
spikes/rechecks/differing/env_nonliteral_key.rb. Built with the framework
on 2026.12.21.20492 on 2026-12-22, it prints `set: 0.0.0.0` (the top of
this document).

- The generated C of that build read the key through `sp_strbuf_read_pub`,
  which published the key's handle in `_sp_ret_strbuf`, and the result of
  the `ENV` read was then taken from `_sp_ret_strbuf`. An unset variable
  was not affected. `ENV["LITERAL"]` was not seen to be affected, and the
  same method in programs that require `cybertrain/core` or `cybertrain`
  answered the value.
- Upstream, read: d509dadcc2 ("Remove the String return publication
  channel", merged in matz/spinel#12115) and 54e8719fad ("Return ENV
  fallback Strings through the handle view") remove
  `sp_strbuf_read_pub` and `_sp_ret_strbuf`; neither name occurs in lib/
  or src/ at 2026.12.21.20494, and both commits are in the pin. Neither
  commit adds a test, and no upstream test reads `ENV[variable]` beside a
  partial framework load.
- Status: passes (run), no workaround:
  spikes/rechecks/differing/env_nonliteral_key.rb, built with the
  framework on 2026.12.21.20492, prints `set: 0.0.0.0` as expected. No
  workaround was ever written. Rule 123 (spikes/NOTES.md) asks new code to add no
  `ENV[variable]` read, and `Config.env_or` still reads `ENV[name]`
  unguarded (cybertrain/config.rb).
- Asked of Spinel: nothing, since the program passes on the pin; the
  request to clear `_sp_ret_strbuf` went with the channel. Not reported
  upstream.

## Written up on 2026-11-21

Items AT to AW are differences from CRuby that spikes/NOTES.md records as
part of a rule (112, 52, 17 and 27) and that have an item here. AX has no
rule. AY is rule 124. Every status below was established by reading
matz/spinel at the pin 2026.12.21.20494 (the fixing commit and its test);
nothing was compiled or run on the pin.

### AT. `File#stat` on an open File stats its path, not the descriptor

Rule 112. The program is spikes/phase5/flock_fstat.rb. Closed: fixed by
matz/spinel#12626 (test/file_instance_stat_reads_descriptor.rb), which the
pin carries (read); the program prints CRuby's result in the run of
2026-12-22. `CLI::BuildLock#same_file?` takes `f.stat`
(cybertrain/cli/build_lock.rb), with no `IO.for_fd`.

### AU. `String#strip` on a String with an invalid byte returns it

The other half of rule 52 (AD is its `byteindex` half). Closed: fixed by
matz/spinel#12625 (merge d8b2d3f378, test/strip_invalid_utf8_raises.rb,
whose first case is the item's call), which the pin carries (read);
rechecks/differing/invalid_utf8.rb prints CRuby's result in the run of
2026-12-22. CyberTrain never had a workaround: request text is validated with
`Query.utf8!` (rule 52, kept for AD) before anything strips it.

### AV. A class used above its definition runs, where CRuby raises NameError

Rule 17. The program is
spikes/rechecks/differing/class_before_definition.rb. Closed: fixed by
matz/spinel#12630 (merge 298116edff, test/class_read_before_header_raises.rb),
which the pin carries (read); the program prints CRuby's result in the
run of 2026-12-22. CyberTrain never had a workaround; rule 17's
advice, a definition order CRuby accepts, is how the framework is written.

### AW. Socket bytes are tagged UTF-8: `IO#gets`, and an append to a UTF-8 String

Rule 27. The program is spikes/rechecks/differing/socket_bytes.rb. Closed:
fixed by matz/spinel#12629 (merges 5c8863d7d1, a3ddbf3fb7 and 2005f857a5,
test/socket_bytes_append_incompatible.rb), which the pin carries (read);
the program prints CRuby's result in the run of 2026-12-22. CyberTrain
never had a workaround; it frames network buffers by byte
(`byteindex`, `byteslice`, `bytesize`), which is right under both runtimes
and stays as advice in rule 27.

### AX. `JSON.parse` does not count an innermost empty Array or Object against the nesting limit

It has no rule in spikes/NOTES.md: no code is written differently because
of it.

```ruby
require "json"
begin
  JSON.parse(("[" * 101) + ("]" * 101))
  puts "parsed"
rescue StandardError => e
  puts "#{e.class.name}: #{e.message}"
end
```

CRuby prints `JSON::NestingError: nesting of 101 is too deep`: its
default `max_nesting` is 100, and an Array counts when it opens. Spinel's
parser returns an empty Array or Object on the closing bracket before it
checks the nesting depth (packages/json/sp_json.c: `jp_array` and both
object parsers return before `jp_check_nesting`), so an innermost empty
container is not counted and the program prints `parsed`. This is the
same at origin/HEAD and at the pin (read). packages/json/test/json_parse_nesting.rb
nests only around a scalar, and no test or document in matz/spinel
covers the empty case. spikes/rechecks/differing/json_parse_nesting.rb
searches for the limit for Arrays around `1`, Arrays with nothing inside
and Objects around `1`.

- Status: not a Spinel behaviour, a candidate for withdrawal. The result
  above is CRuby 3.3.6's, with json 2.7.2. Spinel's package follows json
  2.18.0, the version CRuby 4.0 bundles, whose parser does not count the
  innermost empty container either.
- Today: nothing is worked around. `Cast.parse_json`, `Session.from_json`,
  `Flash.load` and `Stream::WebSocketWriter.client_request` rescue
  `StandardError` around `JSON.parse`, and `JsonBody.parse` turns any
  failure into `QueryMalformed`; no call under cybertrain/ passes
  `max_nesting:`.
- The harm is to an application that counts on the exact bound, for one
  that sets `max_nesting:` to cap what it then walks recursively: a
  document one level deeper than the cap gets through when its innermost
  container is empty.
- Asked of Spinel: count a container against the limit when it opens, as
  CRuby does, so that `[` times 101 raises. Low in harm.
- Not reported upstream.

### AY. A raising method and a raising lambda's call, as blocks of one rescuing method, do not compile

Rule 124. The program is
spikes/rechecks/differing/raising_helper_beside_lambda.rb. Closed: fixed by
matz/spinel#12628 (merge ac8834fd8a, test/yield_block_const_void_call_poly_slot.rb,
which is that program line for line), which the pin carries (read); the
program prints CRuby's result in the run of 2026-12-22.
`Console.unknown_model` and `Console.unknown_record` end in their `raise`
with no typed value after it (cybertrain/console.rb), and test/console.rb
keeps "an unknown model or record raises through a rescuing caller".

## Found while measuring the HTTP layer (2026-11-21)

A baseline of examples/blog's request throughput (script/measure-http-layer)
showed the production server's memory growing without bound under load.
spikes/NOTES.md has it as rule 125.

### AZ. A frozen String made at run time is never freed, and `Symbol#to_s` makes one at every call

Rule 125. On 2026.11.15.7033 the runtime pins every heap String it freezes (`sp_str_freeze_val`
and `sp_str_clone_val` call `sp_slab_pin`, "immortal, as a literal is"), and
`sp_sym_to_s_new`, which `Symbol#to_s` and the Symbol arm of a boxed `to_s`
call, answers a new frozen String each time. So this program grows by about
110 MB on 2026.11.15.7033, where CRuby stays flat:

```ruby
syms = [:alpha, :beta, :gamma]
i = 0
n = 0
while i < 1_000_000
  n += syms[i % 3].to_s.size
  i += 1
end
puts n
```

`("x" + i.to_s).freeze` in the same loop grows by about 124 MB. `sym.name`,
`"#{sym}"` and an unfrozen String do not grow. `SPINEL_GC_STATS=1` reports
the live heap flat (pinned Strings are not counted), which hides the growth
from the collector's own report. In examples/blog, `params[:id]`,
`session[:user_id]`, `t(:key)`, `where(title: ...)` and the like leaked 1 to
4 KB a request: 29 MB to 725 MB in 100 s of `wrk`.

- Today: the framework names a String-or-Symbol key with
  `Cybertrain::Key.string_of` (`Symbol#name`), and freezes only Strings it makes
  once; test/key_text.rb fails if the request path pins again.
- Asked of Spinel: let the collector free a frozen String that is not a
  literal, or answer `Symbol#to_s` with a String that is not pinned. Upstream
  did both, as the status below says.
- Status: passes (run), workaround still in place: on 2026-12-22 the
  programs above stayed near 4 MB of peak RSS, the `clone` shape included
  (the top of this document). The fixing commits and the test are in the
  pin 2026.12.21.20494.
  `Symbol#to_s` is fixed by 37c2966015 (matz/spinel#12115, merge
  d39f280519), `.freeze` of a String made at run time by 6e08d69348
  (#12166, merge e214b34449), and `String#clone` of a frozen String and
  `clone(freeze: true)` by f37fc1310 (matz/spinel#12784, merge df2cee405a,
  test/string_clone_frozen_collected.rb, an RSS bound over 300,000 clones).
  All three are ancestors of the pin. Only the clone fix adds a test
  of the growth; neither the program above nor the `.freeze` loop was run
  on the pin.
  `Cybertrain::Key.string_of` stays in the framework (test/key_text.rb).

## Found on 2026-11-23

The one site other than J that a matched AddressSanitizer build of J's
program reported.

### BA. A collection inside `Thread.new` reads the byte in front of the file name's C literal

Found on 2026-11-23 on 2026.11.15.7033 with a matched AddressSanitizer
build (docs/performance-next.md, "Memory errors"). It has no rule in
spikes/NOTES.md: nothing in the framework is written around it.

- **Status.** Fixed upstream by matz/spinel#12782 (merge 1a0ca2563, commit
  93b90dcdf, test/thread_spawn_birth_file_not_rooted.rb), which is an
  ancestor of the pin 2026.12.21.20494. Read: in the pin's lib/sp_sched.c,
  `sp_Thread_spawn_fiber_at` roots only `arg` and `f`. Nothing was
  compiled. There is no workaround in CyberTrain to remove.

`Thread.new { ... }` compiles to
`sp_Thread_spawn_fiber_at(fiber, arg, "srv.rb", 6)`: the file and line of
the call, kept for `Thread#inspect`. The file is a bare C literal, not
one with the marker byte in front (`SPL`, `(&("\xff" "...")[1])`) that
every Ruby String literal gets. A `sp_Thread_spawn_fiber_at` that roots
`file` as a String (`SP_GC_ROOT_STR(file)`) and then calls
`sp_Thread_spawn_fiber` lets a collection inside the thread record's
`sp_gc_alloc` mark that root: `sp_mark_string` reads `file[-1]` to find
the String's kind, and for a bare literal that byte is not part of the
object. The root serves no purpose: `sp_thread`'s `birth_file` is
commented "rodata" (lib/sp_sched.h), and neither `sp_thread_scan` nor
`sp_Fiber_scan` marks it.

```ruby
require "socket"

def spawn(i)
  server = TCPServer.new("127.0.0.1", 0)
  a = [i]; b = [i]; c = [i]; d = [i]; e = [i]; f = [i]; g = [i]; h = [i]
  Thread.new { server.close; a + b + c + d + e + f + g + h }.join
end

Thread.new { 3000.times { |i| spawn(i) } }.join
puts "ok"
```

spikes/rechecks/2026.11.15.7033/ba_thread_birth_file.rb, which prints
`ok` under CRuby and compiled. What each part is for:

- The read shows only when a collection runs inside the thread record's
  allocation. `SPINEL_GC_THRESHOLD_KB=1` makes the threshold small. The
  eight captured Arrays make the block's capture struct, allocated just
  before the thread record, large enough to be the allocation that
  passes it.
- AddressSanitizer reports the read only when the byte in front of the
  literal is in a redzone, that is, when an instrumented literal comes
  just before it in the generated C's read-only data. `TCPServer.new`
  emits `(&("\xff" "tcpserver")[1])` into the same function.
- The outer `Thread.new` runs `spawn` on a worker, as J's server runs its
  accept loop on a thread.

Built as docs/performance-next.md says and run with
`ASAN_OPTIONS=detect_leaks=0:fast_unwind_on_malloc=0:halt_on_error=0:use_sigaltstack=0`
and `SPINEL_GC_THRESHOLD_KB=1`, it reported on 2026.11.15.7033 a
global-buffer-overflow, a read of size 1 in `sp_mark_string`
(lib/sp_gc.h) from `sp_gc_mark_all`, `sp_stw_collect`, `sp_gc_alloc` in
`sp_Thread_spawn_fiber` and `sp_Thread_spawn_fiber_at`, "1 bytes before
global variable", the literal `"ba_thread_birth_file.rb"`.
(`use_sigaltstack=0`: without it this program, which lets its threads
end, stops at its first thread's exit with "AddressSanitizer failed to
deallocate 0x10000 bytes", the thread's alternate signal stack.)

- **Harm.** None seen. The byte only selects how to mark (`sp_mark_string`,
  lib/sp_gc.h): 0xfe or 0xfa marks a heap String, 0xfd marks the handle
  the header names, 0xf1 a String born in its handle, 0xf9 the bytes
  themselves as a GC object, and anything else does nothing. A literal
  whose byte in front were one of those values would be taken for a heap
  object: a write into read-only data for 0xfe, a pointer read from in
  front of the literal for 0xfd. Whether one is there depends on the C
  compiler's layout of read-only data.
- Today: nothing in CyberTrain, which starts threads with `Thread.new`
  and cannot avoid it.
- Asked of Spinel: drop the root of `file` in `sp_Thread_spawn_fiber_at`
  (one line), or pass the file name as a marker-prefixed literal. Sent
  with the first form as matz/spinel#12782 (`fix/thread-spawn-file-literal`),
  merged; `make rt-san-check` shows the read before the fix.

### BB. An offloaded call that ends before its caller looks leaves its wake byte, and the next call on that pipe holds the worker

Found on 2026-11-29 on 2026.11.27.7037 while removing CyberTrain's Ruby
lock wait (AB, spikes/NOTES.md rule 80): at `SPINEL_WORKERS=1` a lock
holder's `sleep` came back only when the waiter's offloaded call gave up
at 5 s.

- **Status.** Passes (run), no workaround: on 2026-12-22
  spikes/rechecks/2026.11.15.7033/bb_offload_stale_byte.rb left no pipe
  holding a byte through 1,000,000 instant calls (it was stopped at its
  time limit). Fixed upstream by matz/spinel#12929 (merge 6d13736c19,
  commit 75b2fb453b, test/ffi_offload_wake_byte.rb, tightened by #13016),
  which is an ancestor of the pin 2026.12.21.20494. Read: the pin's
  lib/sp_sched.c drains the pipe with
  `{ char buf[16]; while (read(p[0], buf, sizeof buf) > 0) {} }` before it
  goes back to the free list. There is no workaround in CyberTrain to
  remove; rule 80 is kept for AB.

`sp_offload_call` (lib/sp_sched.c) queues the job and then loops while
`done` is 0: it waits on the job's pipe with `sp_sched_wait_io`, reads
the byte the offload thread writes just before it sets `done`, and once
it has read it (`got`) waits the moment out in `sched_yield()`. When the
offload thread finishes the call, writes the byte and sets `done` before
the caller's first look at `done` (a fast call, or a caller preempted
after it queued the job), the loop never runs and the byte stays in the
pipe, which goes back to the free list. Without a drain, the next call
on that pipe finds the byte at once, sets `got`, and spins in
`sched_yield()` until its own call is done: the worker is held for that
whole call, and at one worker no other green thread runs. Its own byte
is left behind as well, so the pipe stays that way; the free list is a
stack, so a one-caller program keeps getting it back.

spikes/rechecks/2026.11.15.7033/bb_offload_stale_byte.rb makes instant
offloaded calls until a pipe of the process holds a byte (counted with
`FIONREAD`), then sleeps 0.05 s on a green thread beside a 1 s offloaded
call. FFI, so there is no CRuby run; the sleep should come back after
about 50 ms.

- Today: CyberTrain's SQLite calls that wait for a lock are offloaded
  (rule 80, cybertrain/db/sqlite_ffi.rb), and the pin's drain is under
  them.
- Asked of Spinel: drain the pipe before it goes back to the free list.
  Sent as matz/spinel#12929 with test/ffi_offload_wake_byte.rb, which
  holds the caller with SIGALRM so the byte is left within a few thousand
  calls; merged.

## Found on 2026-12-11

### BC. Compiling test/polymorphic.rb beside the generator's enum scanner never ends

Found on 2026-12-11 on 2026.12.07.16714 (09027cec), Linux x86_64, while
adding model enums (docs/design.md D136). `spin test test/polymorphic.rb`
compiled in 58 s on main; with D136's generator (commit 8719400b of
saeki-mototsune/CyberTrain, branch claude/model-enum) it was still in
Spinel's analysis after 40 minutes, at one CPU.

- Where it loops (gdb, three samples): `an_phase_class_structure` →
  `settle_mixin_aliases` → `call_target` → `ct_version` →
  `ct_version_at` → `ct_meet_after` → `lr_in_body` → `lr_ext_of`.
- What brings it: the test requires the generator (for its stale check)
  and defines polymorphic models; the hang needs both and the enum
  scanner's tokenizer (`EnumScan.enum_tokenize` and its helpers). Every
  other test that compiles the generator beside models compiled
  (gen_models_compiles, has_many_through, nested_includes, gen_dialect,
  gen_manifest, gen_model_validation, gen_runner_models,
  framework_names_compiles, decimal_contract). Bisecting the scanner gave
  no single construct: removing some of its methods let it compile, and
  adding token kinds back or restructuring the loop did not.
- What CyberTrain does with it: test/polymorphic.rb does not require the
  generator; its stale check is test/polymorphic_gen.rb, which
  compiles (1 test) as does the rest (10 tests).
- Asked of Spinel: that its analysis of this program ends, and ends in
  about the time main's compile takes.
- Status: fixed upstream after 2026.12.07.16714 (run, 2026-12-23): on
  matz/spinel master 16360dc5d commit 8719400b's test/polymorphic.rb
  builds in 38 s and prints its snapshot. The commit that fixed it was not
  looked for, and the pin was not run, so the workaround stays, under
  rule 127.
- To reproduce: check out 8719400b
  and run `spin test test/polymorphic.rb`. spikes/NOTES.md rule 127.

## Found on 2026-12-20

### BD. The offload pool counts a thread it has just woken as idle, so a burst of offloaded calls can queue one behind long calls

Found on 2026-12-20 on 2026.12.14.16721, Linux x86_64 (4 cores), with
`SPINEL_WORKERS=2` and concurrent SQLite writers: the whole server
stalled for exactly 5 s.

Status on 2026.12.21.20494: open. Run on 2026-12-22 (the top of
this document), the program below prints `bad=2/150` (matz/spinel master
e4afaf5d4: `bad=2/210`). Read: lib/sp_sched.c at 2026.12.21.20492 and on
matz/spinel origin/HEAD (a67486ba6e, 2026-12-22) has the code described
below (`if (!g_off_idle && g_off_threads < SP_OFFLOAD_MAX_THREADS &&
...)` in `sp_offload_call`) and no `g_off_pending`, and the pin does not
change that file.

`sp_offload_call` (lib/sp_sched.c) adds a pool thread only when
`g_off_idle` is 0. An idle thread increments `g_off_idle` before it
waits on `g_off_cv` and decrements it only after it wakes up. A caller
that queues a job signals the condition variable, but the thread it
woke still counts as idle until it runs. A second caller that comes in
that window sees `g_off_idle` > 0, adds no thread, and its job waits in
the queue. With one idle thread and a burst of four calls, all four can
end up on that one thread, one after another. When the calls are long
(a SQLite lock wait that loops in its busy handler for up to 5 s) and a
later one is the call that would end them (the lock holder's next
statement), nothing moves until the long calls give up.

spikes/rechecks/2026.12.14.16721/bd_offload_idle_count.rb: four green
threads start an offloaded C loop that waits up to 1 s for a gate, and
the main thread opens the gate with another offloaded call. FFI, so
there is no CRuby run. Expected `bad=0/30`.

- What CyberTrain does with it: on a WAL connection the busy handler
  gives its pool thread back after `CYBERTRAIN_BUSY_SLICE_NS` (1 ms)
  (cybertrain/db/sqlite_ffi.rb) and the Connection calls again, at the
  end of the queue (`step_again`, `exec_again` and `prepare_again` in
  cybertrain/db/sqlite/connection.rb), so a queued holder waits about a
  millisecond. No rule in spikes/NOTES.md names BD.
- Asked of Spinel (not built or tried here): count the jobs that are
  queued and not yet taken, and add a thread when the idle threads are
  all spoken for. In `sp_offload_call`, under `g_off_mu`, before the
  job goes on the queue: spawn when `g_off_idle <= g_off_pending` (and
  below the thread cap), then `g_off_pending++`; in `sp_offload_main`,
  `g_off_pending--` when a thread takes a job off the queue; reset it in
  `sp_offload_atfork_child`.
- Fixed by matz/spinel#17177, in 2026.12.26.20500. The slices stay all the same: the
  pool has a cap, and the log line of a long wait is written between two of
  them (design.md D175).

## Found on 2026-12-22

### BE. An instance variable in a stored block run with `instance_exec` reads nil

Found on 2026-12-22 on 2026.12.21.20492, Linux x86_64 (gcc 13.3.0, `-O 0`),
while checking what rule 2 says. A stored block handed to `instance_exec`
compiles, and a method or a reader called in it reaches the receiver. An
instance variable in a block registered in a class body does not: it reads
nil, with no error. On 2026.11.15.7033 such a block raised
NotImplementedError when reached.

spikes/rechecks/2026.12.21.20492/be_instance_exec_ivar.rb registers three
blocks in a class body and runs them on an instance:

| | CRuby 3.3.6 | 2026.12.21.20492 |
| --- | --- | --- |
| `{ puts "ivar: #{@user.inspect}" }` | `ivar: "ann"` | `ivar: nil` |
| `{ puts "reader: #{user.inspect}" }` | `reader: "ann"` | `reader: "ann"` |
| `{ \|page\| puts "argument: #{page.user.inspect}" }` | `argument: "ann"` | `argument: "ann"` |

- Status: closed, fixed by matz/spinel#18203 in 2026.12.26.20500. matz/spinel master
  e4afaf5d4 printed the same as 2026.12.21.20492; docs/limitations.md documents NotImplementedError only
  for a `self` read nested in a block the compiler cannot trace.
- rechecks/2026.11.15.7033/r02_instance_exec_stored.rb calls only a method,
  so it passes and does not show this.
- What CyberTrain does with it: nothing new. Callbacks and DSL blocks take
  their receiver as an argument (rule 2), and the guides say why.
- The cause: an instance variable in a class body is rewritten to the
  class's accessor before it is known which self a block there runs under.

### BF. A class method's `super` into an extended module's method runs for the superclass when called on a subclass

Found on 2026-12-22 on 2026.12.21.20494 (cb807c61), Linux x86_64 (gcc
13.3.0), while moving the models' `create` into a module the model extends
(docs/design.md D222).

`module Creates; def create = new; end`, `class Base; extend Creates; def
self.create = super; end`, and a subclass
(spikes/rechecks/differing/super_into_extended_method.rb):

- A subclass that extends Creates again: `Again.create` answers a Base
  instance (CRuby: an Again), so its own methods are NoMethodError.
- A subclass that does not: `Plain.create` answers a Plain, which runs
  Plain's overrides, but a method only Plain defines is NoMethodError
  ("undefined method 'only_plain' for an instance of Plain").
- With `def self.create = new` on Base in place of the `super`, or with no
  `create` on Base, both answer as under CRuby.
- What CyberTrain does with it: an STI subclass's `create`, `create!` and
  `from_row` are generated in the subclass, so an application's `def
  self.create(attrs = {}) ... super` on the table model is not what its
  subclasses run (test/model_sti.rb). spikes/NOTES.md rule 128.
- The cause: the module's method behind Base's own is a copy under a
  hidden name, which the pass that works out a `super`'s value did not
  look up; and a repeated `extend` was taken for one that changes
  something. Found with it: the method a class method's `super` runs
  called the parent's hook and not the subclass's override.
- Status: closed, fixed by matz/spinel#18206 and #18614 in 2026.12.26.20500.

### BG. A `{}` default written with values of two types keeps type inference from settling

Found on 2026-12-22 on 2026.12.21.20494 (cb807c61) and on matz/spinel's
2026.12.22 release, Linux x86_64 (gcc 13.3.0), from a warning in the build of
examples/blog: "type inference did not converge in 128 rounds".

spikes/rechecks/2026.12.21.20494/bg_empty_hash_default.rb, 12 lines of code,
runs all 128 rounds. It needs all of:

- a parameter whose default is an empty Hash (`payload = {}`);
- writes to it in the method under Symbol keys, or under String keys, of
  values of two types (values of one type settle);
- a call that hands it to a method which is also given a Hash with keys of
  two types.

Two passes undo each other in every round. Read in src/analyze_pass.c of
the pin and seen on 2026-12-23 in a build of it that prints each change of
the parameter's type:

- `infer_param_hash_value` narrows it, from a Hash of any keys
  (`poly_poly_hash`) to one of Symbol keys (`sym_poly_hash`; `str_poly_hash`
  for String keys). It does so for a parameter whose default is `{}` because
  "such a hash is created HERE, not handed in, so narrowing it converts
  nothing", and does not ask where the Hash goes next.
- `join_container_alias_groups`, called from `infer_write_types`, widens it
  back. The parameter of the method it is handed to may hold the same `{}`,
  so the two are one group and take one type, and the other caller's Hash
  makes that one `poly_poly_hash`. It reports a change only when the
  group's type differs from the one it gave last round, so the pass counts
  show `infer_param_hash_value` alone changing something, 126 times of 128.

Values of one type do not start it: Spinel has no type for a Hash of Symbol
keys with values of one type, so nothing is narrowed, and with String keys
the parameter has its narrow type from the first round and keeps it. With
`infer_param_hash_value` made to leave alone a parameter whose type is the
one its group was given, the program above settles in 5 rounds, and a
reduction of the old `Notifications.instrument` in 6 instead of 128. That
was an experiment on these two programs: Spinel's own tests were not run on
it, nor examples/blog. Both functions are the same on matz/spinel master
13075921 (2026-12-23), read only.

- The output is right; the cost is compile time, and it grows with the
  program, since every round visits all of it. examples/blog's server with
  its views embedded, 4 cores, one build each with nothing else running:
  analysis 384 s before the change below and 204 s after it (156 rounds in
  all and 53), the whole build 498 s and 311 s.
- What CyberTrain did with it: `Notifications.instrument` wrote the
  exception into the payload through a method of its own (rule 129), with
  which the program above settled in 6 rounds. It writes it itself again.
- Status: closed, fixed by matz/spinel#18149 in 2026.12.26.20500: the parameter keeps the type its group was given. The C of the 18,769
  programs of Spinel's own suites changes in one that this reaches
  (test/empty_hash_default_slot.rb), which prints its snapshot.

### BH. Following containers to their literals takes a third of a large program's analysis

Found on 2026-12-23, from issue #519 (a large application: about 21 minutes of analysis
for its test program, on 2026.12.14.16721). The program measured is
examples/blog's test bundle, `spinel gen/tests.rb $(spin flags) -I gen/test
-I test -c` with `SP_TIMING=1 SPINEL_NO_CACHE=1`, on Linux x86_64 (gcc
13.3.0, 4 cores), one run each, the three builds running at the same time:

| CyberTrain | Spinel | analysis | of it, `infer_param_types` |
| --- | --- | --: | --: |
| 0.6.0, with its own examples/blog | 2026.12.14.16721 | 334 s | 36 s in 50 calls |
| 0.6.1 | 2026.12.22.1 (its pin) | 465 s | 133 s in 60 calls |
| 0.6.1 | matz/spinel master 364cf7a41 | 302 s | 45 s in 63 calls |

A build of 2026.12.22.1 that counts the walks, on the same application with
one test file: the outermost asks of `container_literals` took 127 s of the
385 s of analysis, in 27 million steps. They came back to the same few
expressions about 100 times each, and a single ask walked up to 57,000
steps: an answer was kept under the depth and the hand-on levels it was
reached at, so the same local was walked again for each pair. One line of
Spinel's own json package (packages/json/json.rb:329) took 32 s of it.

- What fixes it upstream: matz/spinel#17744 keeps an answer across depths
  and levels where neither limit cut the walk, and #17749 keeps the widen
  walks' answers inside a cycle. Both are in 2026.12.26.20500.
- What it says about splitting a test program: with one test file instead
  of 24 the analysis took 385 s, against 465 s for all of them (not run
  side by side). Most of it is the application and the framework, which
  every part of a split program would analyse again.
- Status: closed, fixed upstream (run). The program master writes
  was not compiled or run here.

### BI. A Hash literal with an undefined class as its value is refused without the class's name

Reported on 2026-12-22 in issue #519: a test file built without the model it
names stopped at `{ 0 => Organization.new }`.

- spikes/rechecks/2026.12.22.1/bi_undefined_class_in_hash_literal.rb is
  refused with `unsupported hash literal (key/value type): node 3
  (HashNode)`. The value's type is unknown because the constant is, and the
  message says only that the literal has no type.
- `[Missing.new]` and a plain `Missing.new` compile, and raise
  `uninitialized constant Missing (NameError)` when they run, as CRuby does.
- What would help: the constant's name in the message, or the same NameError
  at run time.
- Status: closed, fixed by matz/spinel#18231 in 2026.12.26.20500:
  the literal raises the same NameError when it runs, also beside a value of
  a known type, where the C did not compile.

## Found on 2026-12-23

All on 2026.12.22.1, Linux x86_64: BJ and BK while writing the generator's
embedded public/ (cybertrain/generator/public_emitter.rb), BL for static
builds.

### BJ. `File.file?` answers true for a named pipe

spikes/rechecks/2026.12.22.1/bj_file_p_on_fifo.rb asks three questions about
a path `mkfifo` made:

| | CRuby 3.3.6 | 2026.12.22.1 |
| --- | --- | --- |
| `File.file?(path)` | false | true |
| `File.stat(path).file?` | false | false |
| `File.ftype(path)` | `fifo` | `fifo` |

- A program that reads what `File.file?` accepts then waits for a writer:
  test/gen_public.rb stopped there until its generator asked the stat.
- What CyberTrain did with it: where a directory is walked and every file in
  it read, the stat was asked (rule 130). `File.file?` is asked again.
- Status: closed, fixed by matz/spinel#18551 in 2026.12.26.20500: `File.file?` asks for a regular file,
  where it asked for a path that exists and is no directory.

### BK. `gsub` with a Hash looks up a binary String's bytes a character at a time

spikes/rechecks/2026.12.22.1/bk_gsub_hash_binary.rb replaces the bytes C3 A9
of a binary String through a Hash that has a key for each:

| | CRuby 3.3.6 | 2026.12.22.1 |
| --- | --- | --- |
| `gsub(/[^a]/n, TABLE)` | `[C3][A9]` | (nothing) |
| `gsub(/[^a]/n) { \|c\| TABLE[c].to_s }` | `[C3][A9]` | `[C3][A9]` |
| the first form on the lone byte FF | `[FF]` | `[FF]` |

- The two bytes are a UTF-8 character, and the Hash is asked for both at
  once, finds nothing, and the text is lost without an error.
- What CyberTrain did with it: the block form (rule 131). The Hash is given
  again.
- Status: closed, fixed by matz/spinel#18585 in 2026.12.26.20500: `sub` and `gsub` with a Hash pass the
  String's encoding to the match, as the other forms do.

### BL. `--file-prefix-map` leaves four kinds of path in the binary

Met while keeping the build machine's paths out of the binary of
`cybertrain build --static`. With `--file-prefix-map "$PWD=."` and
`--file-prefix-map "$PWD/="`,
spikes/rechecks/2026.12.22.1/bl_prefix_map_gaps.rb prints `__FILE__`,
`__dir__` and the `__FILE__` of a second file mapped, and `strings` still
finds the directory in:

- the text of `warn "...", uplevel: 0` (`FILE:LINE: warning: `), which the
  program also prints;
- the load path (`_lp[]`, given to `sp_load_path_seed`), one entry for each
  `-I`;
- the files that a `require` by a computed name can find
  (`sp_load_candidates`, or an `sp_LoadCand[]` in the call), one for every
  file of the program;
- the directory a computed `require_relative` starts from (the argument of
  `sp_require_search`).

The option's help names raise frames, Proc and Method locations, `__FILE__`,
`__dir__` and `#line`, so the last three may be out of its scope by intent.
A mapping for them has a condition the first does not have:
`sp_require_search` compares absolute paths (it expands the entry of the load
path with the working directory), so OLD mapped to a relative NEW in the
table would find no file.

- What CyberTrain does with it: a static build rewrites the C between its
  writing and its compiling (`SPINEL_SKIP_BUILD_IF`): the last three to
  names below `/cybertrain-build`, all alike (rule 132). An ordinary build maps nothing.
- What would help: a way to map the load path and its table together.
- Status: half fixed. The text of the `warn` is mapped since matz/spinel#18730,
  in 2026.12.26.20500. The other three are not, and nothing is asked: the
  program looks files up by them, and the option does not promise them.

## Found on 2026-12-26

### BM. A plain `spin build` compiles again after one with flags

Found on 2026.12.26.20500 by CI's preview-e2e: a second `cybertrain server`
no longer answered from Spinel within 5 s, because its `spin build blog`
compiled the whole application again.

- `spin build NAME -- --incremental`, then `spin build NAME`: up to
  2026.12.23.20499 the second says "up to date"; since matz/spinel#18235 it
  compiles. spin records the flags in build/bin/.NAME.mode and the compile
  command in build/bin/.NAME.inputs, and a plain build does not reuse a
  binary built with flags. That is intended, since `--exceptions=abort`, for
  one, links another runtime.
- What CyberTrain does with it: after a successful incremental build the
  development loops (`Build.run_server`, `Dev::Rebuilder`, the supervisor of
  `cybertrain server`) write the record as the plain build's
  (`SpinStamp.accept_incremental`). The two files are spin's own and not a
  documented interface: when the pin moves, step 16 of `script/preview-e2e`
  shows whether this still holds.
- The same record names every file by its absolute path, and the check that
  does without it compares the times of all the project's directories, which
  `tmp/` moves at every start. So an application moved or copied with its
  times (`mv`, `cp -a`) compiled again at its next `cybertrain server`,
  found by the playground image's smoke check E1. Before the plain build the
  loops make the record name the new directory (`SpinStamp.accept_moved`);
  spin still compares it with what it reads there, and with the files' times.
- What would help: `spin build NAME -- --incremental` answering "up to
  date" for a binary built with the same flags, `spin run` taking such
  flags, and a record whose paths are relative to the project.

## Found on 2026-12-27

### BN. Two things that a subclass of Array does not have of Array's

A class that is `class List < Array` and no more is an Array in 67 small
programs (`is_a?`, `case`, `map`, `+`, `==`, `dup`, JSON, a typed Hash's
value, an attribute, a splat, a destructuring), run with the type known and
with it known only at run time. Two differ, both with the type known:

| | CRuby 3.3.6 | 2026.12.26.20500 |
| --- | --- | --- |
| `answer { list << "x" }`, the block's last value (spikes/rechecks/2026.12.26.20500/bn_array_subclass_append.rb) | `["x"]` | the C does not compile: "invalid use of void expression" |
| `case list in [first, *]` (bn_array_subclass_pattern.rb) | matches | `NoMatchingPatternError` |

- `x = (list << "x")` and `def add(list) = list << "x"` compile, and so do
  both programs with a plain Array.
- What CyberTrain does with it: `RequestList`, the Array that the request's
  lists are, defines `<<` (by `push`, and answers itself) and `deconstruct`
  (rule 133).
- What is asked: the value of `<<` in a block, and an Array pattern that
  takes a subclass of Array as the Array it is.
- Status: closed on @@TAG@@ (matz/spinel#21763 and #21764). `RequestList`
  defines neither `<<` nor `deconstruct` (cybertrain/request_list.rb);
  test/params_rails.rb.

The next two are on 2026.12.26.20500, Linux x86_64, too, found while the
models learned Rails' declarations.

### BO. Opening `class Array` takes the class from an Array's objects

```ruby
class Item
  attr_reader :name

  def initialize(name)
    @name = name
  end
end

module Registry
  @items = Array.new(1) { Item.new("a") }

  def self.show
    puts @items[0].name
  end
end

class Array
  def second_last = self[-2]
end

Registry.show
```

CRuby prints `a`; the compiled program raises "undefined method 'name' for
an instance of Item (NoMethodError)". The method added is never called, and
any will do, a `def self.x` too; the place of the `class Array` lines does
not matter. Without them, with `class Hash` in their place, or with the
Array in a local variable of the main program, it prints `a`.

- What CyberTrain does with it: nothing opens `class Array` (rule 134). An
  application that does loses its tests first: `Cybertrain::Test` keeps its
  cases in such an Array.
- What would help: the element's class kept as it is in a program that does
  not open Array.
- Program: spikes/rechecks/2026.12.26.20500/bo_array_opened.rb.
- Status: closed on @@TAG@@ (which change fixed it was not looked for). It
  never had a workaround. Active Support's methods stand on `Enumerable` and not on
  `Array` (design.md D285).

### BP. A superclass named by another constant is a mismatch

```ruby
class Base
  def hello = "hello"
end

Record = Base

class Post < Base
end

class Post < Record
end

puts Post.new.hello
```

CRuby compares the classes and prints `hello`; the compiled program raises
"superclass mismatch for class Post (TypeError)". With `Record` in both
places, or no superclass in the second, it prints `hello`.

- What CyberTrain does with it: a model is opened twice, in gen/models and
  in app/models, so what an application may name as its superclass is a class
  (`ActiveRecord::Base`, ApplicationRecord), and gen writes the name the
  model's file has (rule 135, docs/design.md D267).
- What would help: the check comparing the classes, not the names.
- Program: spikes/rechecks/2026.12.26.20500/bp_superclass_by_alias.rb.
- Status: closed on @@TAG@@ (matz/spinel#19805). `ActiveRecord::Base` and
  ApplicationRecord stay classes of their own (design.md D267).

### BQ. A lazy enumerator cannot leave the method that makes it

```ruby
class List
  def to_a = [1, 2, 3]
  def each_lazily = to_a.lazy
end

puts List.new.each_lazily.map { |x| x.to_s }.first(1).inspect
```

CRuby prints `["1"]`; Spinel refuses the program: "unsupported a lazy chain
held in an instance, class or global variable or a constant (an
Enumerator::Lazy is fused into the call that forces it; keep the chain in a
local or force it where it is built)". `List.new.to_a.lazy.map { |x| x.to_s
}.first(1)`, one expression, prints `["1"]`.

- What CyberTrain does with it: a relation answers Enumerable's methods by
  handing its block to the Array's (rule 136, docs/design.md D137), and
  `lazy` is not among them.
- What would help: the enumerator as a value, as `each_with_index` without a
  block is one.
- Program: spikes/rechecks/2026.12.26.20500/bq_lazy_out_of_a_method.rb.
- Status: closed on @@TAG@@ (which change fixed it was not looked for). It
  never had a workaround. A relation still has no `lazy`; `to_a.lazy` does it
  (design.md D137).

### BR. `find` of an object that may also be an Array is Enumerable's

```ruby
module Finders
  def each(&blk) = [1, 2].each(&blk)
  def find(id) = "found #{id}"
  def copy = dup

  def some(all)
    return [1, 2] if all

    rel = copy
    rel
  end
end

class List
  include Finders
end

puts List.new.some(false).find(2)
```

CRuby prints `found 2`; the compiled program prints an Enumerator, what
Enumerable#find answers without a block. The C calls that method with no test
for the classes that define `find`; when `some` ends in `copy`, `dup` or
`self`, or has one more `return List.new`, the test is there. `detect` does
the same; `first`, `take`, `count`, `min`, `drop` and `include?` do not. A
class method that answers the object (`def self.all = List.new`), given to a
method that is given an Array elsewhere, shows it too.

- What CyberTrain does with it: a relation's `select` answers a relation or an
  Array, and has a `return same_relation` that is never taken (rule 137). An
  application whose own method answers a relation or an Array writes
  `find_by(id: id)`.
- What would help: the test for the classes that define the method, whenever
  the receiver is boxed.
- Program: spikes/rechecks/2026.12.26.20500/br_find_of_a_late_receiver.rb.
- Status: closed on @@TAG@@ (which change fixed it was not looked for).
  `TypedRelation#select` has no `return` for its type
  (cybertrain/relation/typed.rb); test/relation_enumerable.rb.

### BS. JSON passes over a `to_json` that has keywords by name

```ruby
require "json"

class Named
  def to_json(state = nil, only: nil) = "\"post\""
  def to_s = "to_s"
end

class Splat
  def to_json(state = nil, **options) = "\"post\""
  def to_s = "to_s"
end

puts JSON.generate([Named.new, Splat.new])
```

CRuby prints `["post","post"]`; the compiled program prints `["to_s","post"]`,
and `{ post: Named.new }.to_json` the same. `(*state, only: nil)` and `(state,
only: nil)` are passed over too; `(state = nil)`, `(*)` and `(*state,
**options)` are called. `(only: nil)` alone is called with the state and
raises ArgumentError, as in CRuby.

- What CyberTrain does with it: `Model#to_json` and `Relation#to_json` take
  `**given`, so that they are called inside a Hash or an Array, and raise
  there: the state has not the options, and a column to leave out would be
  written (rule 138, docs/design.md D137).
- What would help: calling every `to_json` that takes one argument, or an
  error for one that does not.
- Program: spikes/rechecks/2026.12.26.20500/bs_to_json_with_keywords.rb.
- Status: closed on @@TAG@@ (matz/spinel#21761). `to_json` of a record and of
  a relation still takes `**given`, which it hands to the model's own
  `as_json` (cybertrain/model.rb, relation/records.rb).

### BT. A module's method on an object of a class that does not include it

```ruby
module Listed
  def where(name)
    rel = copy
    rel.name = name
    rel
  end

  def copy = dup

  def list
    out = empty
    out << name
    out
  end
end

class Base
  def initialize(name) = @name = name
  attr_accessor :name
  def names(other) = Base.new(other).where("x").list
end

class Kid < Base
  include Listed
  def empty = Array.new(0) { "" }
end

puts Kid.new("a").where("b").list.inspect
begin
  puts Kid.new("a").names("k").inspect
rescue NoMethodError
  puts "no such method"
end
```

CRuby prints `["b"]` and `no such method`. The C of the compiled program does
not compile: "implicit declaration of function 'sp_Listed_list'" in
`sp_Base_names`. The same without the chain, `Base.new(other).list`, compiles
and raises NoMethodError as in CRuby.

- What CyberTrain does with it: `Relation` has a method of the name that does
  nothing, which the module's takes the place of (rule 139).
- What would help: the NoMethodError that the shorter program raises.
- Program: spikes/rechecks/2026.12.26.20500/bt_method_of_a_module_not_included.rb.
- Status: closed on @@TAG@@ (matz/spinel#21765). Relation has no
  `add_records__calc` of its own (cybertrain/relation/grouped.rb);
  test/relation_calculations.rb.

### BV. `next` in the block of `String#each_line` ends the kept block around it

```ruby
$kept = []
def keep(&blk) = $kept << blk

keep do
  "a\nb\n".each_line { |line| next if line == "a\n" }
  puts "after each_line"
end
keep do
  "ab".each_char { |char| next if char == "a" }
  puts "after each_char"
end
keep do
  "ab".each_byte { |byte| next if byte == 97 }
  puts "after each_byte"
end
keep do
  "a\nb\n".lines.each { |line| next if line == "a\n" }
  puts "lines.each is right"
end

$kept.each { |blk| blk.call }
```

CRuby prints the four lines. The compiled program prints `lines.each is right`
alone: `next` in the inner block ends the outer one, without an error, so what
stands behind the loop does not run. `each_line`, `each_char` and `each_byte` do
so where they stand directly in a block that is kept and called later
(`def keep(&blk) = $kept << blk`) or in a lambda. The same loop is right inside
an `each` in that block, in a method, in a block that is called at once or
yielded to, and at the top level, and so are `Array#each`, `times`, `scan` and
`gsub` in the kept block.

- What CyberTrain does with it: a loop over a String's lines or characters that
  stands directly in a kept block, as a test's is, has no `next` (rule 141).
- What would help: `next` ending the block that it stands in.
- Program: spikes/rechecks/2026.12.26.20500/bv_next_in_each_line_of_a_kept_block.rb.
- Status: closed on @@TAG@@ (which change fixed it was not looked for). It
  never had a workaround in the framework.

## Found on 2026-12-29

The three were met while forms, exceptions and migrations of Rails applications
were compiled with 2026.12.26.20500 on Linux x86_64. The programs below print
what is said of CRuby under CRuby 3.3.6. They have not been compiled yet in this
form.

### BW. `raise SomeError, object` gives `initialize` no type

```ruby
class Row
  def title = "Row"
end

class Form
  def title = "Form"
end

class Invalid < StandardError
  def initialize(thing)
    super("#{thing.title} is invalid")
  end
end

Invalid.new(Row.new)
begin
  raise Invalid, Form.new
rescue Invalid => e
  puts e.message
end
```

CRuby prints `Form is invalid`. In the framework, `raise
ActiveRecord::RecordInvalid, form` took no form object as long as the program had
only `RecordInvalid.new(model)` calls: the parameter of `initialize` has the types
that calls of `new` give it, and the `raise` is not one of them.

- What CyberTrain does with it: one method that nothing need call has the `new`,
  `FormObject#record_invalid__form` (rule 145).
- What would help: a `raise` with a class and an argument counted as the `new` it
  makes.
- Program: spikes/rechecks/2026.12.26.20500/bw_raise_with_an_object.rb.
- Status: closed on @@TAG@@ (matz/spinel#21762). `FormObject` has no
  `record_invalid__form` (cybertrain/form_object.rb); test/form_objects.rb.

### BX. `attr_accessor` with the splat of a frozen list is refused

```ruby
class Form
  KEYS = %i[a b].freeze
  attr_accessor(*KEYS)
end

form = Form.new
form.a = 1
puts form.a
```

CRuby prints `1`. Spinel refuses the `attr_accessor` line.

- What CyberTrain does with it: gen writes the names of the constant into the copy
  of a form object that the program loads (rule 146).
- What would help: the splat of a constant that is a literal list, with `.freeze`
  or without.
- Program: spikes/rechecks/2026.12.26.20500/bx_attr_accessor_of_a_constant.rb.
- Status: closed on @@TAG@@ (which change fixed it was not looked for). gen
  still writes the names out: it reads them itself, those of
  `validates(*KEYS)` too (cybertrain/generator/form_scan.rb).

### BY. A superclass that a call answers is refused

```ruby
class Base
  def self.[](_version) = self
  def name = "Base"
end

class Post < Base[7.1]
end

puts Post.new.name
```

CRuby prints `Base`. Spinel refuses the class line: a superclass has to be a
constant. Every migration of a Rails application begins with such a line.

- What CyberTrain does with it: gen/migrate has a copy of each migration with
  `< ActiveRecord::Migration` and the version as a method (rule 147).
- What would help: a line in docs/limitations.md; or a call whose method answers
  `self` read as the class.
- Program: spikes/rechecks/2026.12.26.20500/by_superclass_by_a_call.rb.
- Status: closed on @@TAG@@ (matz/spinel#21766). gen still copies each
  migration of Rails, for the version, `disable_ddl_transaction!`, `def
  self.up` and the connection (cybertrain/generator/rails_migration.rb).
