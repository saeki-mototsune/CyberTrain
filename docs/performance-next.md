# Performance: what is left

Where CyberTrain's request path stands after the work in
[benchmark.md](benchmark.md), and what could still be done, with the
measurement behind each item so nobody has to repeat it. The request-path
sections ("Where it stands now", the candidates) were last reviewed on
2026-11-05 against cybertrain 0.4.1 (dade561) and Spinel
2026.11.04.7026, before phases 1 to 5b changed the framework and
examples/blog's pages ([benchmark.md](benchmark.md#the-apps-today)); the
development-flow section is of 2026-11-12 and 2026-11-13. The object counts
were taken again on 2026-11-28 at cybertrain 0.4.3 (1fb44e2) on
Spinel 2026.11.27.7037, and candidates 15 to 20 come from that count. Every
number says which build it is from, and a number from an older build has not
been re-measured unless it says so.

Requests per second are for [examples/blog](../examples/blog), one core, 16
connections, on the cloud VM described in benchmark.md; that VM runs the
same binary 10 to 15% apart from one run to the next, so anything under
about 5% in requests per second cannot be seen directly. Objects allocated
per page are counted instead (deterministic), with `SPINEL_ALLOC_REPORT`,
below.

## Where it stands now

Objects allocated per page, for a returning visitor on a keep-alive
connection, after the seeding bench/run does (30 articles, 10 comments on
the first):

| Build | `GET /articles/1` | `GET /articles` |
| --- | --: | --: |
| cybertrain 0.2.1 (d7d04e8), Spinel 2026.09.12, as counted on 2026-10-09 (Linux) | about 520 | about 525 |
| the same commit and Spinel, counted again on 2026-11-05 (macOS, arm64) | 498 | 510 |
| cybertrain 0.4.1 (dade561), Spinel 2026.11.04.7026, counted on 2026-11-05 (macOS, arm64) | 1,650 | 1,822 |
| the same with candidate 9 done, counted on 2026-11-05 (macOS, arm64) | 1,073 | 1,058 |
| cybertrain 0.4.3 (1fb44e2), Spinel 2026.11.27.7037, counted on 2026-11-28 (Linux x86-64) | 2,446 | 5,123 |
| the same with candidates 15 to 20 done, counted on 2026-11-28 (Linux x86-64) | 1,937 | 2,632 |

At dade561 the build allocated more than three times the objects of
the build this page was first written for; with candidate 9 done it is a
little over twice. The second row is there to show that the
count of 2026-11-05 (another machine, Ruby's Net::HTTP as the client) gives
what the first one gave. The framework and Spinel both changed between the
rows, and the same source was not built on both, so the growth is not
divided between them, except for the 576 closure cells below: the source
line behind most of them is the same in both commits, and the 2026.09.12
build allocates none. [spinel-feedback.md](spinel-feedback.md) E has an
earlier measurement of the same kind (852 objects against 511 for one
source, on 2026.10.09-7009).

The pages grew between 0.4.1 and 0.4.3 (phases 1 to 5b): both are
translated through `t` (about 30 calls on the article page, 50 on the
list), the list prints a comment count per row with
`number_with_delimiter`, and each comment is a component. On 1fb44e2 that
cost the list page more than its rows did: 487 objects in
`I18n.text_in_locale` and 434 in the number settings, most of them the
plural-form probe of candidate 16. The count of 2026-11-28 differs from the
earlier ones in method too: one process, snapshots by signal (under "How to
measure"), the client Ruby's Net::HTTP on one keep-alive connection, the
database seeded with SQL rather than through the form. The two windows of
200 requests counted for each page agree to within 0.3 objects a page (the
job thread's polling, which is not per request).

What is left after candidates 15 to 20, by the function that allocates
(2026-11-28):

| `GET /articles/1`, 1,937 | `GET /articles`, 2,632 |
| --- | --- |
| text values of rows: 26 (candidate 7) | text values of rows: 201 (candidate 7) |
| `Time.at`: 48 (candidate 3) | `Time.at`: 166 (candidate 3) |
| the Arrays of a call's arguments (`eval_args`): 91 | the same: 155 |
| `SafeString`: 93 | `SafeString`: 97 |
| `I18n.interpolate_vars` for the 22 calls with values: about 55 | a Relation per row for `article.comments.size`, with its binds, condition and quoted names: about 350 (`CommentRelation.new`, `Relation#initialize`, `Cast.empty_binds`, `where_term`, `add_where`, `quote_ident`) |
| the session cookie, `Cookies.serialize` in spinel-http: 38 | the same: 38 |

The 1,650 objects of an article page on 2026.11.04.7026 at dade561, before
candidate 9 (which took 566 of the cells and 11 of the `(no-scan)` ones,
and left the other rows as they are):

| Objects | What |
| --: | --- |
| 576 | Closure cells: a heap cell for each local a block captures, allocated on entry to the method that holds the block, whether or not the call reaches the block. `Interpreter#eval_expr` 525, `Helpers#nested_url` 33, `Response#set_header` 8, `Interpreter#exec_each` 5, four others 5 (candidate 9) |
| 444 | `(no-scan)` in the report, allocations that hold no references: the bytes of Strings, mostly. `sp_String_new_inline_len` 119, `Integer#to_s` 26, `hidden_fields` 23, `nested_url` 22, `read_row` 22, `Time.at` 22, substrings 21 |
| 277 | `String` in the report. `button_to` 23, the rows' text columns 22, `helper_call` 18, `render_helper` 15, `HttpParser.parse_head` 15, `Inflector.underscore` 13 |
| 187 | Arrays of mixed values (`sp_PolyArray_new`); which calls make them is not identified |
| 166 | Hashes 81, `SafeString` 32, Arrays of Strings 21, the 12 records, and one each of the request's own objects |

The list page had 756 cells from `eval_expr` (41% of its objects), and has
97 of those Arrays and 60 each for `Time.at`, `read_row` and the rows' text
columns.

Requests per second, from the recorded runs (bench/run does not set
`SPINEL_GC_FULL_INTERVAL`, so these are with the collector's own cadence):

| One core, 16 connections | 2026-10-09 (0.2.1, Spinel 2026.09.12, 2.80 GHz host) | 2026-11-05 (0.4.1, Spinel 2026.11.04.7026, 2.30 GHz host) |
| --- | --: | --: |
| `GET /articles` | 2,641 req/s, 5.6 times Rails | 3,218 req/s, 4.5 times Rails |
| `GET /articles/1` | 2,450 req/s, 12.2 times Rails | 3,201 req/s, 8.8 times Rails |

The hosts differ, so the rates do not compare across the columns: Rails,
unchanged, ran 1.5 to 1.8 times as fast in the later run, and CyberTrain 1.2
to 1.3 times. That is why the lead is narrower; how much of it is the
objects above has not been measured.

Where the time went, per request, when it was last profiled (perf, on
2026.09.12, 2026-10-07 to 2026-10-09), and what is known since:

| Share on 2026.09.12 | What | Since |
| --: | --- | --- |
| about 1/5 | OS thread switches: the fiber of a connection parked on `wait_readable` was woken through the scheduler's monitor thread and the scheduler lock (about 16 `futex` calls per request), and the collector stops the world | Fixed on 2026.10.27.7020, where the park stays on the worker: 2 `futex` and 0.5 context switches per request, most of them the collector's sweeper hand-off and the rest the monitor's timer turns ([spinel-feedback.md](spinel-feedback.md) 4 and 5, measured 2026-10-30). Not re-measured on 2026.11.04.7026 |
| about 1/5 | garbage collection and malloc/free, proportional to the objects above | On 2026.10.27.7020, one CPU, collections are 13% of wall time, 83% of them full; `SPINEL_GC_FULL_INTERVAL=8` gives 16 to 17% more requests a second (spinel-feedback.md 5). Not re-measured on 2026.11.04.7026, whose collector has the same cadence rule |
| the rest | the template interpreter, SQLite, the HTTP parser, sessions | Not profiled again |

The first two rows are Spinel's runtime, not the framework. Two things reach them from outside: fewer
objects, which is what the candidates below are, and
`SPINEL_GC_FULL_INTERVAL=8`, which the Dockerfile `cybertrain new` writes,
examples/blog's and the environment file in [deploy.en.md](deploy.en.md)
set since 2026-10-30.

A profile of the build at dade561 and so before candidate 9: macOS
`sample` on an article page, 2,897 on-CPU samples, no `Set-Cookie` on the
responses. These are macOS shares on arm64, not comparable to the perf table
above:

| Share of on-CPU samples | What |
| --: | --- |
| 74%, inclusive | rendering the template |
| 45%, inclusive | helpers, 42 of it `render_helper` |
| 20% | the collector (`gc_collect`) |
| 16%, inclusive | the comment relation and SQLite |
| at most 11.6% | the interpreter's own work: `Interpreter` and the polymorphic Hash and value calls under it |
| 2.8 / 2.7 / 2.6 / 2 / 1.9% | `Session.load` / `eval_kwargs` / `HttpParser.parse_head` / `Logger` / `Inflector.pluralize` |

`SPINEL_GC_FULL_INTERVAL=8` measured on 2026.11.04.7026 (Linux arm64 in Docker
on a Mac, one process, wrk with 32 connections): `GET /articles` 8,050 to
10,400 req/s, `GET /articles/1` about 9,000 to 11,400, the POST about 5% up.
bench/run leaves it unset, so its published figures are below what a deployment
gets; compare within one setting.

## Candidates, with what is known

Each is an object count per article page unless it says otherwise. The
numbers stay as they were given out (other pages cite 8), so they are in
the order found, not by size: 9 was the largest by far, and is done. Counts
marked 2026.09.12 are from 2026-10-09 and were not re-derived; counts
marked 2026.11.04.7026 are from the reports of 2026-11-05, by the function
that allocates. The code each item names was checked against dade561.

Still open: 1 to 5 and 7. Done: 8, 9, 12 to 21. Overtaken by a later
change: 6. Explained and worked around: 10. Held: 11.

1. **Partial output buffers, about 22 objects on 2026.09.12 (4%).**
   `Interpreter#render` makes a `String.new` per partial and its result is
   converted to an immutable String on return (a second copy). Rendering a
   partial straight into the caller's `@out` when it sits in an output
   position (`<%= render ... %>`) would remove both. It needs
   `render_helper` and the `K_OUT` case of `exec_nodes` to agree, keeping
   the error prefix (`name:line:`) that `call_helper` adds and the
   `strict locals` check. On 2026.11.04.7026: 13 in `Interpreter#render`
   and 19 in `render_helper`, not all of which are the copy.
2. **Route building for nested records, about 23 + 11 on 2026.09.12 (6%).**
   `button_to "...", [@article, comment]` builds the route name
   (`"article_comment_path"`) and an argument Array, and `Gen.segment` makes a
   String per id. A per-request memo of the route name for a model pair
   (like `model_key`) removes the first; an Integer-typed segment in the
   generated `path_for` (interpolating the id without `to_s`) removes the
   second but needs the generator to type its arguments. On
   2026.11.04.7026, after 9: `button_to` 34, `Integer#to_s` 26, `url_for`
   14, `path_for` 13, `nested_url` 11 and the generated URL resolver 11.
3. **`Time` for every DATETIME column, about 22 (4% on 2026.09.12; 22 on
   2026.11.04.7026 too, and 60 on the list page).** The text is no longer
   copied (epoch microseconds are read in C), but `Time.at(...)` still boxes a
   Time per column. A model that kept the epoch Integer and made the Time on
   first read would remove it. Measured upper bound with the whole parse
   skipped: +1.5% (list) and +0.6% (article) in requests per second, before
   the C parse existed. It changes the attribute's typing (a nullable Time
   ivar that is filled lazily), which the generated models avoid on purpose
   (spikes/NOTES.md rules 7 and 43), so it needs a Spinel probe first.
   Probes of rules 7 and 43 pass on 2026.11.04.7026 (docs/spinel-feedback.md,
   "Status by rule"); the lazily filled ivar itself has not been probed.
4. **`Interpreter` environments, about 11 + 21 on 2026.09.12.**
   `render_helper` copies the environment per partial (`env.dup`, about 11
   Hashes) and `eval_kwargs` builds a Hash per call with keywords (about
   21). Sharing the environment and restoring the names a partial assigns
   would remove the first, but a partial's own assignments must stay
   invisible to its caller, so the template compiler would have to list
   them (it already does for block locals). Measured upper bound with the
   copy removed altogether: +0.6%. On 2026.11.04.7026 the article page
   makes 81 Hashes in all; they are not attributed to these two.
5. **`HttpParser.parse_head`, about 12 on 2026.09.12.** Four Strings per
   header line (`line[0, colon]`, `downcase`, the value slice, `strip`). A
   byte-level parse would make one. Browsers send `Host`, `User-Agent` with
   capitals, so the downcase copy stays unless names are compared
   case-insensitively without being stored lowercase, which
   `Request#header` already does for lookups. On 2026.11.04.7026: 15 in
   `parse_head` itself for the headers Net::HTTP sends, not counting the
   slices the runtime's own functions make for it.
6. **Session cookie, about 8 on 2026.09.12.** `Session.load` slices the
   cookie three times and `Crypto.hmac_digest` builds pads and
   concatenations; a streaming SHA-256 (update/finalize) would avoid
   `ipad + data.b`. Spinel 2026.11.04.7026 has `Digest::SHA256.new` with
   `update`, but it keeps the bytes it is given and hashes them when the
   digest is asked for (packages/digest/digest.rb), so it saves nothing
   here: this needs the runtime's SHA-256 state exposed, or a C helper. On
   2026.11.04.7026: 7 in `Session.load`, 5 in `Crypto.hmac_digest`.
   Overtaken on 2026-11-11 (design.md D61): the session cookie is now sealed
   with AES-256-GCM through `Encryptor` (OpenSSL), so `Crypto.hmac_digest`
   is off the session path and the counts above describe 0.4.1. What the
   encrypted cookie allocates per request has not been counted.
7. **Rows, about 30 on 2026.09.12.** `read_row` makes one String per text
   column (an FFI `:str` return copies). Reading text columns lazily would
   need the statement to stay open, or a C helper that copies into a
   model-owned buffer; both change who owns the memory. On 2026.11.04.7026
   each text value is two allocations, a String and its bytes: 44 on the
   article page (22 values), 120 on the list page.
8. **Idle keep-alive connections, CPU at rest (not objects): done
   2026-10-30.** Between requests the server's wait for the next request head went in
   `ACCEPT_POLL` (0.1 s) slices so that a connection noticed `#stop`, and
   each slice was a park, a timer and a monitor turn. It now parks once for
   `read_timeout`, and the drain shuts the read side of the idle
   connections, which wakes their threads with EOF on CRuby and Spinel
   alike (a close would too, but would cut off a connection that had just
   taken its next request). One CPU, 10 s windows, Spinel 2026.10.27.7020:

   | Idle connections | Before | After |
   | --: | --: | --: |
   | 100 | 1.7% of the CPU, 289 switches/s | 0.6%, 193/s |
   | 1,000 | 8.8%, 2,361/s | 0.8%, 192/s |

   A TERM with 1,000 idle connections open now exits in 0.13 to 0.29 s
   (three runs). Requests a
   second under load did not drop (2,674 / 2,496 / 2,984 before, 2,817 /
   2,762 / 3,068 after, alternated on one CPU).
9. **Closure cells, 576 on 2026.11.04.7026 (35%); 525 of them in
   `Interpreter#eval_expr` (756 on the list page, 41%): found and done
   2026-11-05.** On this Spinel a method that holds a block allocates a
   heap cell for every local the block captures as the method is entered
   (`_cell_n = sp_gc_alloc(...)` at the top of the generated C), on every
   call. The Hash literal case of `eval_expr` was
   `n.ipairs.each_with_index { |key, i| hash[key] = eval_expr(n.ikids[i], env) }`,
   which captures `n`, `env` and `hash`: three cells for each of the 175
   calls of `eval_expr` an article page makes (252 on the list page),
   though neither page has a Hash literal. The line was there on
   2026-10-09, and the 2026.09.12 build allocates nothing for it. The same
   shape, a block on a path the usual call does not take, was in
   `Helpers#nested_url` (3 cells a call, 33 a page: the `each_with_index`
   after the two-item early return) and `Response#set_header` (4 a call, 8
   a request: the rebuild of a header stored under another spelling). The
   first two are `while` loops now and the third's rebuild is a method of
   its own (`respell_header`):

   | Objects per page | `GET /articles/1` | `GET /articles` |
   | --- | --: | --: |
   | Before (dade561) | 1,650 | 1,822 |
   | After | 1,073 | 1,058 |

   Requests per second were not measured. Ten cells a page are left:
   `Interpreter#exec_each` 5 (the block of its Hash case; once per loop,
   not per item), `Router#call` 2, and one each in `Flash.load`,
   `Interpreter#capture` and `Response#to_http`. For new code on the
   request path: a block that captures locals costs its method a cell per
   captured local on every call, so write a `while` loop, or keep the
   block in a method that is called only when it is needed.
10. **A second worker added nothing to the pages on 2026.11.04.7026 (not
    objects): explained and worked around 2026-11-05.** In the run of 2026-11-05 `SPINEL_WORKERS=2` on two cores
    gives 0 to 2% more requests a second on the pages and 19% on the POST,
    against 9 to 25% and 58% on 2026-10-09. The cause is in how this Spinel
    counts workers, not in the framework: an explicit `SPINEL_WORKERS=N`
    counts the main thread, which in a server only waits, so N=2 served
    every request from one OS thread (spinel-feedback.md L). Done
    2026-11-05: `Application.spinel_workers` asks Spinel for one more worker
    than `config.workers` when it is above 1 (pull request #128); in one
    later session two workers then gave +24%, +44%, +22% and +44% (list,
    article, static file, POST). The recorded two-core rows predate that
    ([benchmark.md](benchmark.md), "Reading the results").
11. **Compiling templates to Ruby methods for production (held, not
    objects).** The interpreter's own work was at most 11.6% of the profile
    above, so removing all of it gives about 13% in requests per second. What
    fewer objects would add to that through the collector has not been
    measured, and candidate 9 has taken part of the interpreter's share since.
    The environment stays a Hash of polymorphic values, because what a template reads is decided by the
    controller, so generated code would not get fixed types. It would also
    add a second way of running a template beside the one development uses.
    Measured with a prototype and decided 2026-12-22: not introduced
    ([design.md](design.md) D225, which has the conditions to revisit). The
    share above missed the dispatch of helper names, candidate 21.
12. **`includes`, a bulk `WHERE fk IN (...)` load (not objects): done
    2026-11-06 as a feature.** The article page ran 2 queries, not one per
    comment, so examples/blog did not have the N+1 this removes, and it was
    held as a performance item. It shipped as a feature: `includes` /
    `preload` on the generated Relation (design.md D47).
13. **Several processes on one port (not objects): done 2026-11-05.**
    In the run of 2026-11-05 `SPINEL_WORKERS=2` added nothing to the pages
    (candidate 10, since explained), and processes did. `CYBERTRAIN_REUSE_PORT` lets N processes share a port on Linux
    ([design.md](design.md) D35, [deploy.en.md](deploy.en.md)). Linux arm64 in
    Docker on a Mac, wrk with 32 connections, `GET /articles/1`, without
    `SPINEL_GC_FULL_INTERVAL`: 9,100 req/s with one process, 15,200 to 16,900
    with two, 27,300 to 28,000 with four; the POST stays at 5,000 to 6,000,
    since SQLite has one writer. With the interval set, one against two
    processes alternated over six rounds: median 10,055 and 16,702 req/s, 1.66
    times. These are not figures for the VM above.
14. **`Set-Cookie`, CPU rather than objects: done 2026-11-05.**
    `URI.encode_www_form_component` runs a regular expression per character,
    about 11% of the CPU on a page that writes the session on every response
    in a macOS profile. `Cookies.serialize` now skips it for a value of
    unreserved bytes (`Query.plain?`), and `Session.dump` no longer pads
    base64, which is what kept 2 of 3 session lengths on the slow path. A
    padded cookie of the sealed form still loads. Dump and serialize together went from 15.6 to 2.1 µs
    for a value of about 205 bytes. On a page that writes one such cookie, six
    alternated rounds gave a median of 1.24 times the requests against 1.03 for
    the control (Linux arm64 in Docker on a Mac). The gain on a real session
    POST could not be read: the comments table grew during the run.

15. **Row keys, 119 (`GET /articles/1`) and 379 (`GET /articles`) on
    2026.11.27.7037: done 2026-11-28.** `read_row` stores each value under
    the column's name, which `execute` remembers once per SQL text, and a
    Hash copies an unfrozen String key (`sp_hash_key_from_bytes` returns a
    frozen String as it is). The remembered names are frozen now, so every
    row keeps them as its keys. 2,446 to 2,372 and 5,123 to 4,762.
16. **The plural-form probe, 6 Strings per bundled lookup: done
    2026-11-28.** A text found only in the bundled dictionary (the number
    helpers' settings, date formats, error messages) is returned after
    checking that the application holds no plural form under its key, and
    `plural_forms_at?` built the six keys as six Strings (12 objects; a
    reduced program on the pin). It writes them into one buffer in turn (2
    objects), in a `while` loop (candidate 9). 2,372 to 2,342 and 4,762 to
    4,132.
17. **`t` with no keywords: done 2026-11-28.** The template helper
    recomputed the lazy scope from the template name per call (about five
    substrings), and built an options Hash (with its typing Array and a
    closure cell) and an empty Hash of interpolation values even when the
    call had no keywords. The scope is remembered per template name for the
    request, as the model keys are; a call with no keywords shares one empty
    options Hash per Helpers and one empty values Hash per process, neither
    written to. 2,342 to 2,101 and 4,132 to 3,511.
18. **`number_with_delimiter` of a small Integer: done 2026-11-28.** An
    Integer between -999 and 999 was turned into text, parsed into a
    Decimal and rendered back, after the template helper had read the
    delimiter and the separator. Its answer is its `to_s` whatever those are,
    so the module function and the helper return that first. 3,511 to 2,639
    on the list (the article page has no number). Larger numbers take the
    old path; a per-request memo of the number settings would help them,
    and is not done because neither page reads a setting any more.
19. **Keyword and Hash-literal names in templates: done 2026-11-28.**
    `eval_kwargs` and the Hash literal case of `eval_expr` build a Hash per
    evaluation under the names the parser gave, unfrozen, so each name was
    copied every time, as in 15. Compile freezes copies once per template.
    2,101 to 2,061 and 2,639 to 2,637.
20. **`dom_id` per record: done 2026-11-28.** `Html.dom_id` underscored
    the model name per call (about six objects), and a comment component
    calls the template's `dom_id` once per comment. The template helpers
    pass the model key they already remember per request
    (`Helpers#model_key`). 2,061 to 1,937 and 2,637 to 2,632.
21. **Finding a helper by its name (instructions, not objects): done
    2026-12-22.** `Helpers#helper_call` was a `case name` over some seventy
    names, and `name` is untyped to Spinel, so each `when` was a boxed
    comparison: 32% of the instructions of rendering the blog's list on
    2026.12.21.20494. It is `case "#{name}"` now, which compares Strings
    (`case name.to_s` changed nothing). Instructions per request, under
    valgrind: 7.73 to 6.41 million on the list of 20 articles and 8.51 to
    6.10 on the article page with 20 comments (17 and 28% less); with 200
    articles and 100 comments, 55.8 to 45.9 and 32.7 to 22.5 (18 and 31%).
    Rendering alone takes 32 to 37% less. The pages are the same bytes,
    nonce and CSRF token aside. Found while measuring compiled templates
    ([spikes/compiled_views/](../spikes/compiled_views/README.md)). The generated `Gen::Routes.path_for` has
    the same shape and is left: about 5%.

Looked at on 2026-11-28 and left:

- The lazy key whole (`"articles.show.title"`) remembered per template and
  key, beside candidate 17's scope: most keys are used once per page, and
  remembering one costs a copy of the key, so it would save about 14
  objects on the list page.
- `Cookies.serialize`, 19 slices per response that writes the session:
  in spinel-http, a separate package with its own releases
  (CONTRIBUTING.md, "Working on spinel-http").
- The list page's Relation per row (`article.comments.size` after
  `includes(:comments)`: a `CommentRelation`, its condition, binds and
  quoted identifiers, about 12 objects a row): whether the reader of a
  preloaded association can answer `size` without building one is a
  question for the generated model, a generator change with examples/blog's
  gen/ regenerated, and was left out of this round.

Not attributed yet on 2026.11.04.7026, and each larger than candidates 1
to 7: the 187 Arrays from `sp_PolyArray_new` and the 119 allocations of
`sp_String_new_inline_len`. The report names the runtime function that
allocates, not the framework method that called it; a debugger does
(under "How to measure").

## The development flow (2026-11-12)

Not the request path: the time a developer waits while building an
application. Measured by one script on a 4-core x86-64 Linux VM (Ubuntu
24.04, gcc 13.3; about a third as fast per core as the Mac of the
2026-11-05 figures below), Spinel 2026.11.04.7026: a new application,
the object cache (`~/.cache/spinel`) empty at the start, each step timed
to the first response that shows it. Before is 34c9b7e, after is the
branch that left `db/schema.rb` alone when unchanged, built gen and db in
spin's debug mode and made the server's first build the incremental one
(docs/design.md D12 has what was changed and why;
[spinel-feedback.md](spinel-feedback.md), "Build time", the causes that
are the compiler's and spin's).

| Step | Before | After |
| --- | --: | --: |
| `cybertrain new` | 17.4 s | 11.3 s |
| `db migrate`, the first migration | 118.5 s | 68.4 s |
| `db migrate` again, nothing pending | 106.0 s | 64.3 s |
| `db status` after that | 73.6 s | 0.1 s |
| `cybertrain server`, first start | 87.6 s | 88.0 s |
| a controller edit, the first after the start | 121.2 s | 78.1 s |
| a controller edit, the second | 63.5 s | 65.6 s |
| a route added (gen's C changes) | 88.9 s | 85.5 s |
| the server stopped and started, nothing changed | 18.9 s | 9.6 s |
| the server started after a controller edit | 103.7 s | 68.3 s |
| `db status` after that edit | 78.3 s | 62.4 s |
| `db migrate` with one new migration | 117.4 s | 88.2 s |

- The before column is the kinder of two baselines. gen's C is 4.15 MB
  for a framework at `/home/user/CyberTrain`, 44 KB under the 4 MiB at
  which spinel splits a unit, and gen then takes 38 s to build; at the
  88-character path of this run its `#line` directives put it over, and
  it took 18 s. With the short path the same steps were timed by hand at
  38 s (`new`), 157 s and 147 s (the two `db migrate`), 130 s (first
  start) and 136 s (first edit).
- What is left is Spinel's analysis of the whole program: 44 s of every
  edit (the second edit did not move), and 48 of the 57 s `bin/db.rb`
  takes to build, which every `db` command pays once after any Ruby file
  changed, gen's own output included (the 64 s and the 62 s above). The
  analysis grew 4.2 times in the week the framework grew 2.3 times
  ([spinel-feedback.md](spinel-feedback.md), "Build time").
- Not tried here: leaving the subsystems an application does not call
  out of its program (done since, below), and a `bin/db.rb` that requires
  only the migrator, which is still open. A db program that requires
  `cybertrain/db/cli` and `cybertrain/config` alone analysed in 8 s
  instead of 48 s and built in 13 s at `-O0` instead of 57 s (against
  `require "cybertrain"`, 2026-11-12). It was not built because
  `bin/db.rb` loads `config/app.rb`, which is application code
  (examples/blog's calls `Cybertrain::Scheduler.cron` and
  `Cybertrain::Job.prune_done`), so the slim program does not compile for
  such an application; and leaving `config/app.rb` out would make
  `DB::CLI` fall back to the default database path of the environment and
  ignore a `database_path` the application configures.

### Optional subsystems (2026-11-13)

An application now requires `cybertrain/core` and a line per subsystem it
uses (jobs, streams, feeds, the mailer, the cache, rate limiting), and
`cybertrain new` writes the core alone
(docs/design.md D85). Measured on the same 4-core VM and Spinel at fabd28a:
one application made with `cybertrain new --path`, `generate scaffold
article title:string body:text` and `db migrate`, copied, and the copy's
`require "cybertrain/core"` replaced by `require "cybertrain"` in
`bin/NAME.rb` and `bin/db.rb` (two directories of equal path length, so
the `#line` directives are the same length). One compile at a time,
nothing else running.

| Step | `cybertrain` | `cybertrain/core` | Change |
| --- | --: | --: | --: |
| Methods compiled (`cg_methods`) | 2,767 | 2,205 | -20% |
| `phase=analysis`, two compiles | 52.6 s, 52.1 s | 38.4 s, 38.9 s | -26% |
| Generated C | 15.7 MB | 12.7 MB | -19% |
| `spin build NAME`, `~/.cache/spinel` empty | 108.3 s | 83.4 s | -23% |
| `spin build NAME -- --incremental`, a controller edit, three edits | 68.3 s, 61.6 s, 66.4 s | 42.3 s, 52.9 s, 47.1 s | about -27% |
| `cybertrain db status` after a controller edit (rebuilds `bin/db.rb`) | 84.0 s | 60.0 s | -29% |

- The analysis and the method count are `spinel bin/NAME.rb -c -o x.c
  --force --timing $(spin flags)`. The edits follow a warm incremental
  build: three edits of `articles_controller.rb`, each built and timed
  alone (an added comment, then two changed flash messages). `db status`
  was run once first, so the build it timed is the one the edit caused.
- A spike before the work (2026-11-13: a throwaway copy of the framework
  at a915504 with the subsystems cut out by hand, a scaffolded `article`
  application, one compile at a time) found the same proportion; the
  framework has grown since, and the saving held: about 14 s of every
  edit and every `db` command. Its cuts, cumulative:

  | Cut, cumulative | Methods | Analysis |
  | --- | --: | --: |
  | none (two compiles) | 2,690 | 41.6 s, 40.7 s |
  | WebSocket feeds, the feeds role, `Background` | 2,634 | 41.1 s |
  | streams, SSE, the stream endpoint and poller, Turbo Streams | 2,502 | 37.4 s |
  | the mailer and `net/*` | 2,378 | 37.0 s |
  | the jobs page and the `jobs` command | 2,351 | 36.0 s |
  | jobs, the scheduler, the lease, cron, the worker role | 2,203 | 32.1 s |
  | the cache and rate limiting (two compiles) | 2,176 | 31.2 s, 30.0 s |

  Two compiles of one tree differ by about 1 s, so only two steps are
  above that: streams and jobs, about 4 s each. The method count does not
  predict the saving: the 180 methods of feeds and the mailer bought
  nothing that could be measured. The spike's reading, which D85 took
  over, was that what costs is what is wired into code every program
  reaches (the template helper dispatch, the middleware stack, the server
  role's boot), not what is merely defined; the table agrees with it and
  did not test it further.
- The binary of the core application served `/articles`, `/articles/new`
  and `/up` with 200, answered `/cybertrain/stream` with 404, and
  `./NAME worker`, `jobs` and `feeds` with the line each needs and status 1.
- `require "cybertrain"` is unchanged, so an existing application and
  examples/blog build as before. The playground image runs `cybertrain new`,
  so its blog now starts on `cybertrain/core` like any new application and
  builds faster; the tutorial steps that need a subsystem add its line. The application's
  tests are not cut: `cybertrain test` compiles them as one program with
  `require "cybertrain"` (design.md D83, D85), so the test build still
  compiles the whole framework.

### Optional subsystems again (2026-12-25)

Measured again on Spinel 2026.12.23.20499 and the framework at b6084ac, on a
4-core cloud container: `cybertrain new --path`, `generate scaffold article
title:string body:text`, `db migrate`, and copies of `bin/NAME.rb` that differ
in their `require "cybertrain..."` lines only. One run each, `spinel ...
$(spin flags)` with nothing else running, except the edits: two of each, and
light work (CRuby tests) ran beside those of the core.

| `bin/NAME.rb` requires | Methods | `phase=analysis` | Full build | Binary | A controller edit, `--incremental` |
| --- | --: | --: | --: | --: | --: |
| `cybertrain` | 5,301 | 148 s | 261 s | 16.8 MB | 174 s, 169 s |
| the core, jobs, streams, mailer, `mailer/later`, `rate_limit` | 4,911 | 136 s | 232 s | 15.8 MB | - |
| `cybertrain/core` | 4,085 | 95 s | 183 s | 13.3 MB | 111 s, 118 s |

- One subsystem on top of the core, `-c` (analysis and C only), three or four
  compiles side by side: the core alone 113 s, streams 121 s, feeds 124 s, `rate_limit`
  124 s, the mailer 126 s, jobs 127 s, the telemetry sender 133 s,
  `mailer/later` (with the mailer and jobs) 140 s, all of them 169 s. Leaving
  one out saves little; leaving out all saves a third.
- The console, the desktop support and the development loop are the core's.
  A throwaway copy without the three built in 180 s to an 11.9 MB
  binary: 1.4 MB less and no time to speak of, so they are not worth a line.

## Things that are not worth doing again

All measured, see benchmark.md and spikes/NOTES.md for the numbers.

- Spinel's collector settings (`SPINEL_GC_*`, `SPINEL_SCHED_POLL`): within
  noise of the defaults or slower on 2026.09.12. Not so on 2026.10.27.7020:
  on one CPU `SPINEL_GC_FULL_INTERVAL=8` gives +16 to 17% on both pages
  and `SPINEL_GC_CONC=0` +5%, because the default full cadence collapses
  to nearly every collection full (spinel-feedback.md 5). A larger
  `SPINEL_GC_THRESHOLD_KB` still does not help on its own. The deploy
  files set the interval (above); `SPINEL_GC_CONC=0` is left out, because
  it helps only on a one-CPU host. The interval's figures on
  2026.11.04.7026 are above, measured with one process; `SPINEL_GC_CONC=0`
  was not re-measured there.
- jemalloc for the pages: 1.3 to 1.4 times the requests on 2026.09.12
  (2026-10-09), -3 to +1% in the run of 2026-11-05 on 2026.11.04.7026 (the
  POST still gains 18% on one core). It stays an option in spin.toml, off
  by default.
- A park-free read (`wait_readable(0)` before the real wait): the next
  request is never there yet with this load, so `futex` and `epoll_wait` per
  request did not move. On 2026.10.27.7020 a park no longer leaves the
  worker (one `epoll_ctl` and one `epoll_wait`); not re-measured there.
- A `Static` that lists `public/` once: +19% for the static file, nothing for
  pages, and a file added later is not served until a restart. A
  precomputed ETag for the files embedded in the binary (they are, without
  one: design.md D231) has the same limit, and in
  the deployment in deploy.md Caddy serves `dist/public` before the request
  reaches the binary.
- ccache, `-O0`/`-O1` and mold or lld for dev builds: of about 8 s for one edit
  on examples/blog (2026-11-05), gen took 3.3 s, Spinel's analysis 3.9 s, and
  the C compiler and linker together 0.75 s, of which compiling the two changed
  units 0.2 s and linking 0.05 s. The optimization level made no difference to
  an edit, and `--incremental` already has a content-addressed object cache.
  (2026-11-12: this holds for the application's rebuild. gen and db are
  another matter, now that gen's C compiler time is 13 to 33 s of its build:
  they are built at `-O0`, see "The development flow".)
- A separate binary per model or per request, a thread per request, an external
  SQLite connection layer, or async queries: each adds a boundary or a thread
  switch to a request whose queries are already sub-millisecond, and a query on
  another thread leaves `DB.transaction`.
- HMAC or `read_row` in C by themselves: the Strings still have to be made, so
  the objects stay. Candidates 6 and 7 say what would actually remove them.
- Bundling the tests into fewer programs: whole-program typing means tests
  sharing a program change each other's types, and they would share process
  state. CI is sharded instead.
- An interpreted development mode on CRuby: it hides the Spinel differences a
  developer most needs to see, and needs a shim for every `ffi_func`.
  Superseded on 2026-11-12 by [docs/design.md D87](design.md): `cybertrain
  server` answers an edit from a CRuby preview at once and hands the port to
  the compiled binary when its background build finishes, so the
  differences still show; one Fiddle shim implements the FFI DSL for every
  `ffi_func`.
- A process-wide cache behind a `Mutex`: stalls requests with
  `SPINEL_WORKERS=2` (rule 57, seen on 2026.09.12 and not tried since).
- `Foo.new(<fresh String>)`: do not write it; bind the String to a local, or
  use `SafeString.of` (rule 58, a use-after-free).

## What would change the picture: Spinel

These are for the runtime, not for this repository; the full list, written
up as issues, is [spinel-feedback.md](spinel-feedback.md).

- A full-collection cadence that does not fall to every cycle for a
  server's request garbage (spinel-feedback.md 5: 83% of collections are
  full; fixing the interval at 8 is worth 16 to 17% on one CPU), and no
  sweeper thread when the process has one CPU (5%). Open: measured on
  2026.10.27.7020, and the code behind it is the same on 2026.11.04.7026.
- Closure cells allocated where the block is made, not at method entry, so
  that a call which never reaches the block pays nothing (candidate 9,
  which CyberTrain now writes around in three methods). New on 2026-11-05;
  written up as spinel-feedback.md AA on 2026-11-13.
- A `:str` FFI return that does not copy (candidate 7; spinel-feedback.md,
  "FFI and tools").
- `Array#clear` and Hash values of objects boxing their containers (rule
  56; not re-checked on 2026.11.04.7026).
- Fiber parking without a hand-off to the monitor thread: done on
  2026.10.27.7020 (spinel-feedback.md 4).
- A constructor that roots its arguments before it allocates (the cause of
  rule 58): no longer asked for. No reduced program shows it on any build,
  and the workaround is accepted as how CyberTrain is written
  (spinel-feedback.md, "Accepted as Spinel constraints", 2026-10-28).

## How to measure

- Objects per request: build with `cybertrain build`, then run
  `SPINEL_ALLOC_REPORT=/tmp/alloc.txt SPINEL_ALLOC_SITES=1 ./blog` from
  `dist/`. On 2026.11.27.7037 the report is written when the process gets
  `SIGUSR1` (`SPINEL_ALLOC_REPORT_SIGNAL` names another), not when the
  server stops on TERM, and each line is `alloc;<function>;<type> <count>`,
  the function already named on Linux too, followed by `# bytes` lines.
  So one process does: warm up, signal and copy the file, 200 requests,
  signal and copy, and the difference of each line over 200 is the
  page's (2026-11-28). On older builds the report is written when the
  server exits and counts
  everything since it started, the boot and the seeding included: run it
  twice with the same seeding, once with 200 requests for the page and
  once with 400, and divide the difference of each line by 200. Each line
  is a site, a type and a count. On macOS the site is already a function
  and an offset; on Linux `addr2line -f -e ./blog <offset>` names it. A
  type printed as `scan_0x...` is the address of a runtime scan function:
  subtract the load address (a site's address minus its function's in
  `nm`) and look it up in `nm` (`sp_cell_scan_rbval` and
  `sp_cell_scan_ptr` are closure cells). The address changes from run to
  run, so match such lines by site.
- What a method allocates on entry: `spinel bin/blog.rb -I ../.. -S`
  (from examples/blog, with the pinned Spinel) prints the C; look for
  `_cell_` and `sp_gc_alloc` at the top of the function.
- Who allocates: `gdb` with `break sp_str_concat`, `sp_str_dup`,
  `sp_String_new_len`, `sp_proc_new_meta` ... and `bt 3` on one warm
  request (the names are 2026.09.12's; on 2026.11.04.7026 the ones to
  break on are `sp_PolyArray_new` and `sp_String_new_inline_len`).
- Time: `bench/run`, and for a quick comparison alternate two binaries
  several times (the spread is 5 to 8%).
- Memory errors: an AddressSanitizer build needs the runtime built with
  the sanitizer as well as the program. Do not use the recipe this
  document used to give, `spinel app.rb --cc=<script running cc
  -fsanitize=address ...>`: it compiles only the program with the
  sanitizer and links Spinel's stock runtime. From 2026.10.25-7018 on
  (every Spinel that carries 3282ca43f, the pin included) the layout of
  `sp_Fiber` depends on that flag. The two sides then disagree by 32
  bytes, and a threaded program reports memory errors that are not there.
  That was J (spinel-feedback.md J). On
  2026.09.12 the two layouts agreed and the old recipe was sound. The
  matched build, in a checkout of the pinned tag (`Cybertrain::SPINEL_TAG`
  of `Cybertrain::SPINEL_REPOSITORY`), with `spinel` the pin's own:

  ```sh
  make build/rt-san/libspinel_rt_mt.a
  spinel -c -O0 --no-line-map app.rb -o app.c
  cc -O0 -g -fno-omit-frame-pointer -fsanitize=address,undefined \
     -fsanitize-recover=address \
     -ffp-contract=off -DSP_THREADS -ftls-model=initial-exec \
     -DSP_INT_OVERFLOW_MODE_RAISE -Ilib -Ilib/regexp -c app.c -o app.o
  cc -fsanitize=address,undefined -g app.o \
     build/rt-san/libspinel_rt_mt.a -lm -lpthread -o app
  ```

  Run it with
  `ASAN_OPTIONS=detect_leaks=0:fast_unwind_on_malloc=0:halt_on_error=0`.
  `-O0` to `spinel` matches the `cc -O0` after it: at `-O0` the driver
  asks for the larger fiber and main stacks that unoptimised C needs.
  These lines worked on 2026.11.15.7033 (Linux x86_64, 2026-11-23) for
  J's program, a threaded program with no packages. They have not been
  run on a CyberTrain binary yet. The defines are the ones the pin's
  driver passes to `cc` for a threaded program, and the runtime archive
  is built with `-fsanitize=address,undefined`, so the program is too.
  For another Spinel, take them from what its driver runs (`--cc=` a
  script that logs its arguments) and from tools/rt_san_check.sh, which
  is what `make rt-san-check` runs. A program without threads links
  build/rt-san/libspinel_rt.a without the two thread flags. One that
  uses bundled packages (openssl, FFI) also links their objects under
  build/rt-san/packages-mt and the libraries its C names on its
  `/* SPINEL_LINK: ... */` lines. The archive target does
  not build those objects (only `make rt-san-check` has them as
  prerequisites), so make each by its path first, for example
  `make build/rt-san/packages-mt/openssl/sp_openssl.o`; the Makefile's
  `RT_SAN_PKG_MT_OBJS` lists them. A matched build of J's
  program reports one site that is not J: a one-byte read in front of a
  string literal in `sp_mark_string`, the collector's tag-byte test.
  That is spinel-feedback.md BA: `Thread.new` hands the runtime the
  program's file name as a bare C literal, and the runtime roots it as a
  String. A report whose stack ends in `sp_Thread_spawn_fiber_at`, 1 byte
  before the file name, is BA. The runtime archive and the program are
  built with `-fsanitize-recover=address`, so `halt_on_error=0` lets a
  run go on past it. Add `use_sigaltstack=0` for a program whose threads
  end before it is stopped: without it AddressSanitizer stops at the
  first thread's exit, failing to unmap its alternate signal stack.
  The object slab (on by default; 2026.09.12 had none) recycles freed
  slots itself, so with it on AddressSanitizer does not see a freed
  object being read: run a matched build both ways, with
  `SPINEL_GC_SLAB=0` and with the slab on, the configuration that ships.
  No matched AddressSanitizer run of a CyberTrain binary has been made
  either way. The runs recorded so far on 2026.10.27.7020 and later used
  the old recipe, and have to be repeated before they count.
- Collector behaviour: `SPINEL_GC_STATS=1` prints collections, how many
  were full and the share of wall time once a second; `SPINEL_GC_PHASES=1`
  prints the mark, the sweep, the stop-the-world wait and the slab release
  at exit. On a one-CPU server, pin it (`taskset -c 0`) and drive the load
  from the other CPUs, or the client is what gets measured.
