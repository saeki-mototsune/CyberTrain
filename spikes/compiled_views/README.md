# compiled_views

What templates compiled to Ruby methods would gain and cost against the
interpreter, measured for docs/design.md D225 (issue #479). Not evidence for
an item of docs/spinel-feedback.md: kept while D225 cites it, since its
conditions to revisit start with running these again.

Run on 2026-12-22 with Spinel 2026.12.21.20494 (cb807c61), Linux x86_64, GCC
13.3.0, on a 4-core cloud container that other builds shared for part of the
time. The programs are examples/blog with its views embedded:

| Program | How it renders |
| --- | --- |
| `interpreted` | the framework as it is |
| `stringnames` | the same, with one line of `Helpers#helper_call` changed: `case "#{name}"` for `case name` |
| `compiled` | a method per template, written by `emit.rb` from the interpreter's AST, untyped values |
| `handwritten` | the article index and page, the layout and what they render, by hand with typed arguments |
| `compiled5` | `compiled` with the methods five times over; only its build is measured |

| File | |
| --- | --- |
| [emit.rb](emit.rb) | the prototype backend; its header says what it leaves out |
| [compiled_backend.rb](compiled_backend.rb), [compiled.rb](compiled.rb) | what its methods run on, and the controller's way in |
| [handwritten.rb](handwritten.rb) | the hand-written pages |
| [hook.rb](hook.rb) | the loop that renders a request's page again and again |
| [setup.sh](setup.sh), [build.sh](build.sh), [seed.rb](seed.rb) | the scratch application, one program's build, the rows |
| [measure.rb](measure.rb) | CPU time per render and per request, interleaved; stops if a page's bytes differ |
| [instructions.rb](instructions.rb) | instructions per render and per request, under valgrind |

```sh
spikes/compiled_views/setup.sh /tmp/views
for p in interpreted stringnames compiled handwritten; do
  spikes/compiled_views/build.sh /tmp/views $p     # about 20 minutes of CPU each
done
ruby spikes/compiled_views/measure.rb /tmp/views/blog 9    # needs wrk and python3
ruby spikes/compiled_views/instructions.rb /tmp/views/blog # needs valgrind
```

The framework has had that line since 2026-12-22 (docs/performance-next.md,
candidate 21), after these runs: a new build of `interpreted` is what
`stringnames` was, and the `interpreted` columns below are the framework
before it.

## Results

Instructions, in thousands. "20" is 20 articles, the first with 20 comments;
"200" is 200 articles, the first with 100. A second run of `interpreted` was within
3% of the first.

| Page | | interpreted | stringnames | compiled | handwritten |
| --- | --- | --: | --: | --: | --: |
| `/articles`, 20 (6 KB) | render | 3,750 | 2,357 | 1,447 | 899 |
| | request | 7,606 | 6,368 | 5,369 | 4,795 |
| `/articles/1`, 20 (12 KB) | render | 7,598 | 5,207 | 4,438 | 2,019 |
| | request | 8,341 | 6,134 | 5,214 | 2,776 |
| `/articles`, 200 | render | 26,730 | 17,268 | 10,337 | 6,804 |
| | request | 55,525 | 45,857 | 38,683 | 34,947 |
| `/articles/1`, 200 | render | 31,782 | 21,568 | 18,820 | 8,148 |
| | request | 32,617 | 22,641 | 19,697 | 8,941 |

CPU time in µs, median [min max] of nine rounds:

| Page | | interpreted | stringnames | compiled | handwritten |
| --- | --- | --: | --: | --: | --: |
| `/articles`, 20 | render | 985 [586 1,116] | 768 [459 872] | 490 [261 600] | 268 [144 311] |
| | request | 2,318 [1,990 2,957] | 2,318 [1,769 2,455] | 1,887 [1,624 2,214] | 1,418 [1,267 1,712] |
| `/articles/1`, 20 | render | 2,261 [1,711 2,870] | 1,824 [1,334 2,532] | 1,095 [931 1,786] | 649 [408 733] |
| | request | 3,476 [2,352 3,722] | 2,310 [1,673 3,170] | 2,179 [1,478 2,463] | 1,087 [854 1,227] |
| `/articles`, 200 | render | 5,106 [3,708 7,091] | 4,284 [2,806 6,336] | 2,917 [1,738 3,606] | 1,831 [1,040 2,271] |
| | request | 12,793 [10,410 14,913] | 10,964 [8,830 15,233] | 7,592 [6,014 11,054] | 7,081 [6,016 9,476] |
| `/articles/1`, 200 | render | 6,319 [5,274 8,317] | 6,386 [5,570 8,608] | 3,939 [3,114 5,512] | 1,750 [1,215 2,295] |
| | request | 8,739 [6,743 10,960] | 7,988 [5,986 10,098] | 5,762 [4,170 6,113] | 2,586 [1,809 4,865] |

Builds, CPU seconds of the whole build (user), every run made, and the size of
the binary. The runs of one column shared the machine with different work.

| Program | run 1 | run 2 | run 3 | bytes |
| --- | --: | --: | --: | --: |
| `interpreted` | 1,282 | 1,144 | 1,190 | 17,881,544 |
| `compiled` (17 templates) | 1,365 | 1,254 | 1,229 | 18,208,552 |
| `compiled5` (85) | 1,519 | | 1,327 | 19,121,576 |
| `handwritten` | 1,321 | | | 18,054,536 |
| `stringnames` | 1,017 | | | 17,953,544 |

The three of run 3 ran at the same time; `stringnames` ran mostly alone.
