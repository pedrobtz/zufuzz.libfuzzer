# Assurance

How this package meets the shared `assurance.md` rules. CI checks this
file (r-actions `assurance.yml`), so keep the headings and table
columns as they are.

- **Statuses:** a cell is a fact, `gap #<issue>` or `n/a: <reason>`.
- **Kinds:** delete the ones that do not apply.
- **Tables:** delete a table only when no kind requires it. Delete the
  example rows.

Written at Stage E0 (2026-12-09), when the package is the vendored
libFuzzer and the bridge's probes. Stage E1 (2026-12-09) adds `emits` (the
artifacts a campaign leaves, the re-exec wrapper and the argv libFuzzer
re-executes) and `lifecycle` (the driver and the counter region it
registers, which live as long as the process). E2 (2026-12-09) adds the
fingerprint gate, the per-input controls, the coverage report and the
`-minimize_crash` path of zufuzz's `minimize()`. Gate A (2026-12-10)
adds the platform comparison and the fork parent's memory. E3
(2026-12-10) adds the preload object, Configuration B and the startup
check. Stage E4 (2026-12-10) completes the file: the analyzers,
alloc-failure and mutation checks, the bridge's R-free core against
libFuzzer itself (`tools/bridge/driver`), and the native-coverage gaps
read (below).

## Kinds

`compiled` `lifecycle` `emits`

## Required checks

`Where` names the workflow file under `.github/workflows/` that runs the
check. Add `(own)` when that workflow is the package's own rather than a
call to r-actions.

| Check         | Status  | Where             |
| ------------- | ------- | ----------------- |
| sanitizers    | done    | native-checks.yml |
| valgrind      | done    | native-checks.yml |
| rchk          | done    | native-checks.yml |
| gctorture     | done    | gctorture.yml     |
| analyzers     | done    | libfuzzer.yaml (own) |
| alloc-failure | done    | alloc-failure.yaml |
| mutation      | done    | mutation.yaml     |

- **analyzers** is clang's static analyzer (`tools/ci/analyze.sh`, the
  `clang-analyzer` job of the package's own `libfuzzer.yaml`, on every
  pull request): `bridge.cpp`, `bridge_core.cpp` and `preload.cpp`, every
  finding an error, and a canary leak it must report. r-actions'
  `analyzers.yml` (still called by `native-checks.yml`) passes GCC's
  `-fanalyzer` through `CFLAGS` and so reads no C++ (#12). A leak on a
  path ending in `Rf_error()` is beyond it (`noreturn`); alloc-failure
  covers those.
- **alloc-failure** sweeps `tools/alloc-exercise.R`: the probes, then
  `zflf_run_driver()` with `-help=1` over a 64-site region and a coverage
  writer. Each failure must surface as the bridge's
  `zufuzz.libfuzzer: cannot allocate` or R's own error, and after a
  failure inside `zflf_run_driver()` the driver must run on a second call. libstdc++ is exempt: libFuzzer's
  `operator new` ends in `std::terminate()`, in vendored code that is
  never patched (design, 2026-12-10).
- **mutation** mutates `src/bridge_core.cpp` against
  `tools/bridge/driver` (dispatch, and pull requests that change either).
  The rest of `bridge.cpp` calls R or ends the process; Mull needs an
  executable to kill a mutant, so the R suite stays its test. The first
  run (2026-12-10) killed 62 of 74. The six non-equivalent survivors were
  all in the tee's EINTR and short-write handling. The scripted-fault
  checks of #27 kill them, and the run after them killed 69 of 74. The five
  that survive are equivalent:
  - the saturation bound `> 255` written as `>= 255` (line 22);
  - the `-jobs` default's `> 0` on an unsigned value, and the `<` of its
    minimum (lines 166 and 167);
  - two of the tee's loop bounds (lines 205 and 216), where a zero-byte
    write or copy changes nothing.

## Boundaries

One row per boundary the package crosses. An oracle knows the answer:

- a conformance suite or test vectors;
- a reference implementation;
- a round trip;
- equivalent inputs compared;
- the bytes the other side received.

"No crash" is not an oracle.

<!-- markdownlint-disable MD013 -->
| Boundary                                         | Oracle                                                                                                                       | Carried by                                                        |
| ------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------- |
| `crash-<sha1>` of an escaped R error             | the fixture's known input `"zf"`: the artifact's bytes, its SHA-1 name, libFuzzer's "Test unit written to" line, exit 77     | tests/testthat/test-bridge.R                                      |
| `crash-` / `timeout-` of native crashes and hangs | the same input and SHA-1 under SIGSEGV, SIGILL, SIGBUS (with and without R's handler) and both hangs; exits 77 and 70      | tests/testthat/test-signals.R                                     |
| the re-exec wrapper, read by `/bin/sh`           | the shell itself: a stand-in Rscript prints the arguments and `R_NO_SEGV_HANDLER` it received, for quotes, spaces, `$`, backquotes and UTF-8 | tests/testthat/test-wrapper.R                                     |
| argv re-executed by `-fork`, `-jobs`, `-minimize_crash` | libFuzzer's own log naming the wrapper as the command, the jobs' logs, and the minimized input equal to the fixture's minimal `"zf"` | tests/testthat/test-reexec.R                                      |
| zufuzz's counter region, registered with libFuzzer | the site count the harness reports against libFuzzer's "Loaded 1 modules (N inline 8-bit counters)" and "N PCs" lines      | tests/testthat/test-bridge.R                                      |
| the fingerprint gate (`ZUFUZZ_EXPECT_FINGERPRINT`) | the fixture's two fingerprints as run-once computes them: a campaign aborts on the expected one only, after returning from the other, and on neither for a third | tests/testthat/test-gate.R |
| a finding's fingerprint across engines           | the same bytes under run-once, `replay()` and AFL++'s fork server (`afl-tmin`, afl-engine job) give the companion's fingerprint | tests/testthat/test-gate.R |
| `before_each`, `rng_seed`, `gc_torture` per input | zufuzz's run-once over the same inputs: identical per-input log lines, and `set.seed(42)`'s first draw | tests/testthat/test-controls.R |
| `coverage_out`, written during a campaign        | zufuzz's run-once report over the inputs that completed, on a clean exit, a finding and a timeout (two of them `_Exit()`) | tests/testthat/test-coverage.R |
| `minimize()` through `-minimize_crash`           | the fixture's own edge between two errors (6 bytes), and a log of the inputs libFuzzer's minimizing steps ran | tests/testthat/test-minimize.R |
| the bridge on each platform (Gate A): macOS with Apple clang, Linux with ASan in `LD_PRELOAD` | plain Linux's outcome of every E1–E2 fixture (status, artifacts, sidecars, libFuzzer's and zufuzz's lines), checked on each plain Linux leg | tests/testthat/test-gate-a.R |
| the `-fork` parent over 10 000 escaped errors (Gate A) | its own memory, the median over the second tenth of the errors against the last tenth, within libFuzzer's corpus bytes plus 1 MiB, and open fds on Linux; run by platforms.yaml in the full profile | tools/gate-a/memory.R |
| the preload object (`preload_path()`), loaded into every process a run starts | `nm`: libFuzzer's interface and the glue defined, none of the functions ASan intercepts, no R symbol referenced, no libR needed (objdump / otool); `libfuzzer.yaml` for the vendored and the clang-archive builds | tests/testthat/test-preload.R; tools/ci/libfuzzer-linux.sh |
| a sanitized target's counters, through the preload (Configuration B) | libFuzzer's own `INFO: Loaded N modules (M inline 8-bit counters)` line in the child against the fixture's R site count: two modules and M above the sites with the preload ahead of clang's ASan runtime, one module and M equal to them without it; ASan's `SUMMARY:` line of the overflow, the same on the artifact's replay | tests/testthat/test-preload.R (platforms.yaml, Ubuntu, required) |
| the startup check's report | libFuzzer's Loaded line in the same stderr: the bridge's native count is M minus the sites, and its warning names where the global scope resolves the sancov registration (the ASan runtime, or the driving libFuzzer when no target is instrumented) | tests/testthat/test-preload.R |
| which processes run inputs, for the startup check (E4, #23) | libFuzzer's own `ParseFlags()` (the vendored `FuzzerDriver.cpp`, included) on random argv, then `FuzzerDriver()`'s order of decisions on the flags it parsed, plus a named case per way E3 misjudged; in R, `-workers` alone and `-fork` with input files turn the check on under Configuration B | tools/bridge/driver (libfuzzer.yaml); tests/testthat/test-preload.R |
| libFuzzer's `INFO: Loaded` line, read by the bridge (E4) | what the vendored libFuzzer's own `TracePC::PrintModuleInfo()` prints for 1 to 12 registered modules of sizes either side of a page, alone and amid other lines | tools/bridge/driver |
| zufuzz's comparison hints, forwarded to libFuzzer (zufuzz Stage 9) | libFuzzer's own tables: after the vendored `__sanitizer_weak_hook_memcmp`, `__sanitizer_weak_hook_memmem` and `__sanitizer_cov_trace_cmp8` run, TORCW, MMT and TORC8 hold the padded pair, against a recording copy of the call; in R, the magic-string, `%in%`, `switch` and fixed-`grepl` fixtures are solved at a fixed seed and budget, and neither the uninstrumented baseline nor `compare = FALSE` solves them | tools/bridge/driver; tests/testthat/test-compare.R |
| stderr through the startup check's tee (E4) | the bytes themselves: files of 0 to 200 000 bytes copied whole, the first 65 535 kept, and kept in full when the write end fails; with read() and write() scripted (#27), a bad input descriptor ends the copy, EINTR is retried on either side, a write that returns 0 gives up its chunk, and a short write is continued | tools/bridge/driver |
| the sidecar beside a finding's artifact | zufuzz's writer, reached through the bridge: `engine` is `libfuzzer` and `sha1` the fixture's input's; its fingerprint equals run-once's for the same bytes | tests/testthat/test-bridge.R; tests/testthat/test-gate.R |
| `DYLD_INSERT_LIBRARIES` on macOS | the outcome recorded, not worked around, with SIP's state in the log: with SIP on the preload does not drive (removed before R starts) and the campaign runs to its budget; with SIP off on arm64, dyld refuses the arm64 object in the arm64e `/bin/sh` and ends it | tests/testthat/test-preload.R (macOS legs) |
<!-- markdownlint-enable MD013 -->

## Objects

One row per object that outlives the call that made it. "Sequences" is
the test of its out-of-order use (abort then read, use after end, use
after free). The guard columns name the test, or say why the guard
cannot apply.

<!-- markdownlint-disable MD013 -->
| Object                                  | Sequences                                                                                                   | Fork                                                                                       | Unwind                                                                                         | Owner                                                                                                   |
| --------------------------------------- | ----------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| the driver, its argv and its preserved R callback | tests/testthat/test-bridge.R: a second run is refused; bad arguments are refused before the driver starts. tools/alloc-exercise.R (alloc-failure.yaml, E4): a call whose allocation fails registers nothing and frees what it took, and a second call then runs | n/a: libFuzzer's -fork and -jobs start new processes through the wrapper, never fork(); tests/testthat/test-reexec.R | tests/testthat/test-bridge.R: an error escaping run_input() and a restart each abort at the bridge | n/a: argv (copied with `strdup`) and the call are kept for the life of the process, which the driver ends; libFuzzer holds pointers into argv |
| the coverage sums and the preserved `coverage()` call | tests/testthat/test-coverage.R: written before the first input, after each changed input, and before the abort of a finding; a report that cannot be written is said and the campaign goes on | n/a: as above | n/a: the writer is zufuzz's code, not the harness's, and runs under the same `R_UnwindProtect()` handler as the target, whose abort test-bridge.R covers; an error in it is caught (test-coverage.R) | n/a: allocated once when the driver starts, kept for the life of the process |
| the counter region registered with libFuzzer | tests/testthat/test-bridge.R: registered once, before the driver; none registered when nothing is instrumented | n/a: as above                                                                              | n/a: registration evaluates no R code                                                          | zufuzz, which freezes the region (`counter_attach("libfuzzer")`) before the engine starts and refuses `uninstrument()` while it holds it (zufuzz#74; tests/testthat/test-compare.R, under ASan in CI); the PC table is the bridge's, never freed |
<!-- markdownlint-enable MD013 -->

## Limits

One row per limit the package enforces. "Straddled by" is the test of
`limit - 1`, `limit` and `limit + 1` on every path that reaches it.

| Limit | Unit                          | Straddled by                                                                                                                |
| ----- | ----------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| none  | n/a: no limit, so no unit     | n/a: E1 enforces no limit of its own; `-timeout`, `-rss_limit_mb` and `-max_len` are libFuzzer's, passed through unchanged |
| a coverage sum saturates at 255 (E2) | hits of one site, over a campaign | tests/testthat/test-coverage.R: 254, 255 and 256 hits against run-once's report; tools/bridge/driver: sums and hits biased to 0, 1, 2, 127, 128, 253, 254 and 255 against a model |
| the startup check keeps the first 64 KiB of stderr (E3) | bytes, 65 535 and a terminating NUL | tools/bridge/driver: 65 534, 65 535, 65 536 and 65 537 bytes, and 4095 to 4097 around the reader's 4096-byte reads |
| a byte hint is at most 64 bytes, libFuzzer's `Word::kMaxSize` (zufuzz Stage 9) | bytes | tools/bridge/driver: 63, 64 and 65 bytes sent as 63, 64 and 64; random lengths 0 to 99, padded pairs read back from TORCW |

## Native coverage gaps

Read at E4 (2026-12-10) from the native coverage job of the last E3 run
(run 48462130698), `src/bridge.cpp`'s functions never entered and lines
never executed:

- **In a child that aborts**: `zflf_on_error()`, `zflf_abort()`,
  `zflf_on_unwind()` and the callback's `abort()`. Each is tested
  (`test-bridge.R`, `test-signals.R`), but a process that ends in
  `abort()` never writes its gcov data, so coverage cannot see them. Not a
  missing oracle.
- **Never called by design**: `zflf_no_input()` (`-help=1` returns before
  any input), and the guards in `zflf_write_coverage()` and
  `zflf_tee_stop()` that their callers already ensure.
- **Allocation failure**: the PC table, the coverage sums and argv, now
  swept by alloc-failure.yaml (above).
- **System-call failure** in the startup check, `driver_help()` and
  `zflf_is_executable()`: gap #24, after 0.1.0 (roadmap).
- **The reason given in an R with a sanitizer runtime**: #25, closed by
  E4 (`test-preload.R` checks the reason against `nm` on R's executable).
- **`dlopen()`, `dladdr()` and `sigaction()` failing** in the engine's
  resolution and the signal reset: the arguments are this package's own
  handle, a live address and valid signal numbers, which none of them
  refuses; no test can reach them without replacing libc.
