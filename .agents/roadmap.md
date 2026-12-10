# zufuzz.libfuzzer: roadmap

Status: draft 2026-12-09. Implements [design.md](design.md), which points
into zufuzz's design. The stages are zufuzz's companion track (E0, E1, E2,
Gate A, E3), moved here from
[zufuzz's roadmap][zrm] on 2026-12-09 and kept under their E numbers so that
zufuzz's references to them stay valid, followed by the portfolio's closing
stages adapted to a package that is never submitted to CRAN.
Target: v0.1.0 on r-universe, the release zufuzz's
[Stage 20][z20] tags. There is no CRAN-submission issue: this package is
never submitted to CRAN (design §13).
Tracking: [v0.1.0 (#1)](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1),
with one sub-issue per stage and one for Gate A.

zufuzz itself does not wait for this package; its Gate B (engine half),
Stages 9, 10, 12 and 17 do. A failed gate means revising scope or
architecture, not building on top.

## Working rules

These come from zufuzz's roadmap and hold for every stage:

- `src/libfuzzer/` is vendored verbatim from a pinned LLVM release recorded
  in `src/libfuzzer/VERSION`; never patch it, work around in the bridge. The
  bridge uses libFuzzer's documented interface only.
- Anything that can kill the process (crash fixtures, hangs, `abort()`)
  runs only in subprocess tests, through zufuzz's `fuzz_file()` or
  `processx`, never in the testthat process.
- Feedback and engine tests use a fixed `-seed` and `-runs`, and fixtures
  built to be solved well inside that budget; no test depends on the fuzzer
  finding an input by luck.

## Stages

<!-- markdownlint-disable MD013 MD060 -->
| Stage | Title | CI | Issue | Pull request | Done |
| --- | --- | --- | --- | --- | --- |
| E0 | [Foundation with vendored libFuzzer](#stage-e0--foundation-with-vendored-libfuzzer) | full | [#2](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/2) | [#15](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/15) | 2026-12-09 |
| E1 | [Bridge: driver, artifacts, signals, unwind](#stage-e1--bridge-driver-artifacts-signals-unwind) | full | [#3](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/3) | [#16](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/16) | 2026-12-09 |
| E2 | [In-process sidecars, fingerprint gate, per-input controls](#stage-e2--in-process-sidecars-fingerprint-gate-per-input-controls) | quick | [#4](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/4) | [#18](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/18) | 2026-12-09 |
| A | [Gate A — Bridge viable in R](#gate-a--bridge-viable-in-r) | full | [#5](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/5) | [#19](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/19) | 2026-12-10 |
| E3 | [Preload object and Configuration B](#stage-e3--preload-object-and-configuration-b) | quick | [#6](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/6) | [#22](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/22) | 2026-12-10 |
| E4 | [Assurance](#stage-e4--assurance) | quick | [#7](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/7) | [#26](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/26) | 2026-12-10 |
| E5 | [Full CI](#stage-e5--full-ci) | full | [#8](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/8) | [#29](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/29) | 2026-12-10 |
| E6 | [v0.1.0 readiness](#stage-e6--v010-readiness) | full | [#9](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/9) | | |
| E7 | [Review](#stage-e7--review) | full | [#10](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/10) | | |
<!-- markdownlint-enable MD013 MD060 -->

Package identity (Title, Description, `Authors@R`, this roadmap, the design
pointer, `CLAUDE.md`) was done before E0, in the pull request that added
this file. The identity items that need code or a workflow to exist
(`.agents/assurance.md`, the native checks) are E0's.

## Stage E0 — Foundation with vendored libFuzzer

**Issue.** [#2](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/2),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** zufuzz Stage 1 (the region accessor), done.

**CI.** `full — first compiled code and a vendored library: sanitizers,
valgrind and rchk must see the vendored tree and the build before anything
is built on it.`

**Goal.** The package installs on Ubuntu (GCC) and macOS (Apple clang) with
the vendored libFuzzer linked into it, and the pin is the one GCC builds.

**Work.**

- `DESCRIPTION`: `Depends: zufuzz` (with `Remotes: pedrobtz/zufuzz` while
  zufuzz is not on CRAN), `Authors@R` adding the LLVM Project as `cph`,
  `SystemRequirements: C++17`, `OS_type: unix`.
- Vendor the libFuzzer file subset from a pinned LLVM release into
  `src/libfuzzer/` (omit Windows, Fuchsia, `FuzzerMain.cpp`,
  `FuzzerInterceptors.cpp`; keep `FuzzerBuiltinsMsvc.h`); `VERSION`,
  `LICENSE.note`, `inst/COPYRIGHTS`; a mechanical update procedure and a
  verify script that re-downloads the release and compares.
- `Makevars` with `CXX_STD = CXX17`, plus the `ZUFUZZ_LIBFUZZER_LIB` /
  `ZUFUZZ_CLANG` override; `Makevars.win` refuses with a message. The DLL
  loads with `local = FALSE` (design §10).
- Replace the scaffold's `src/zufuzz_libfuzzer.c` and placeholder test.
- **First CI job: system GCC on Ubuntu** compiles the vendored tree with R's
  default flags and asserts `LLVMFuzzerRunDriver` and
  `__sanitizer_cov_8bit_counters_init` are defined and `main` is absent.
  This gates the pin. Apple clang is already measured clean.
- The R-CMD-check caller's `runners` drop the Windows rows (`OS_type: unix`).
- The rest of the package's identity, now that there is code: the
  `native-checks.yml` caller (sanitizers, valgrind, rchk, gctorture,
  analyzers), the `vendor.yml` caller over the verify script,
  `.agents/assurance.md` from `templates/assurance.md` with its kinds, and
  the `assurance.yml` caller with `ungated-jobs: fail`.

**Tests.**

- Vendored tree equals the pinned release: the upstream tarball's files and
  checksums, through the verify script, in `vendor.yml`.
- Linked interface: `nm` on the built shared object (defined
  `LLVMFuzzerRunDriver` and `__sanitizer_cov_8bit_counters_init`, no
  `main`), in `tests/testthat/test-build.R` and the GCC CI job.
- An internal `.Call` reaches `LLVMFuzzerRunDriver` and zufuzz's region
  accessor through `R_GetCCallable()`, in `tests/testthat/test-build.R`.
- The override: a build with `ZUFUZZ_CLANG` set links clang's
  `libclang_rt.fuzzer` archive instead of the vendored objects, shown by
  `nm`; a CI step on Ubuntu with clang installed.
- Each platform side: the Ubuntu (GCC) and macOS (Apple clang) legs of
  R-CMD-check. `Makevars.win` has no leg (`OS_type: unix` stops the install
  first); checked by reading.

**Exit criteria.**

- The package installs and `R CMD check` passes on the full profile's
  Ubuntu and macOS legs, sanitizers and valgrind green.
- Every **Tests.** line above exists, uses the named oracle and was seen to
  fail.
- `-pedantic` noise, if any, is silenced locally rather than by patching
  sources.

**Design.** zufuzz [§13][d13] (the `zufuzz.libfuzzer` list), [§16][d16]
items 2 and 8.

**Done (2026-12-09).** Pinned `llvmorg-18.1.8`, the release zufuzz's
`tools/fdp/` already diffs against, which has the `SIGSEGV` chaining and
the keep-going unguided baseline design §4 relies on. GCC 13 (Ubuntu 24.04)
and Apple clang 17 build it; §16 items 2 and 8 are answered there. Recorded
deviations, none changing scope:

- GCC reports three warnings in the vendored tree (`-Wunused-result` and
  `-Wnonnull` under `_FORTIFY_SOURCE`, `-Waddress` under `-Wall`; clang
  none), silenced per object in `src/Makevars.in` with the reason for each.
  `-pedantic` itself adds nothing.
- R 4.6 under `--as-cran` reports the compiled-code findings (`exit`,
  `_Exit`, `stderr`) as a WARNING, not the NOTE design §13 expected, and
  the `-Wno-*` flags above as a "compilation flags used" WARNING. Both are
  in `allowed-warnings` in `R-CMD-check.yaml` and, since r-actions
  v1.56.0 (pedrobtz/r-actions#158), in the `sanitizers`, `valgrind`, `lto`
  and `cran-special` calls; every other warning fails.
- GCC 15 with a sanitizer on refuses to compile `FuzzerTracePC.cpp`
  (its `__sanitizer_cov_trace_switch` "ambiguates" a GCC builtin); that
  object is built with `-fno-sanitize=all`, as compiler-rt builds its
  runtimes unsanitized anyway.
- gctorture runs from its own caller, `gctorture.yml`, as r-actions'
  example ships it, not inside `native-checks.yml`.
- `analyzers.yml` reads C only, and the bridge is C++: the row is
  `gap #12` in `.agents/assurance.md`, with `alloc-failure` (#13) and
  `mutation` (#14), which Stage E4 wires.

## Stage E1 — Bridge: driver, artifacts, signals, unwind

**Issue.** [#3](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/3),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** E0; zufuzz Stage 4 (shared diagnostic and sidecar code) and
Stage 6 (fixtures), both done.

**CI.** `full — signal handlers, R_UnwindProtect and longjmps across
libFuzzer's C++ frames: valgrind, ASan and a dispatched step-20 gctorture
run must see them before E2 builds on the callback.`

**Goal.** A harness run as `Rscript harness.R corpus/` under the companion
is a libFuzzer campaign whose findings land as libFuzzer artifacts.

**Work.**

- The in-process `fuzz()` method: argv, the re-exec wrapper script (sets
  `R_NO_SEGV_HANDLER=1`), region registration through the accessor,
  `LLVMFuzzerRunDriver`.
- The callback: `RAWSXP` copy, `R_UnwindProtect` / `R_tryCatch`, return 0.
- Escaped error: the shared diagnostic and sidecar code from zufuzz Stage 4,
  then `abort()`.
- Reset `SIGSEGV`, `SIGILL`, `SIGBUS`, `SIGINT`, `SIGUSR1`, `SIGUSR2` to
  `SIG_DFL` before the driver, recording what was replaced.
- Fixtures: zufuzz Stage 6's (always-passes, errors on prefix `"zf"`, C NULL
  dereference, R `repeat {}`, C busy loop), plus a harness that calls
  `quit()`, and `SIGILL` / `SIGBUS` fixtures (`__builtin_trap()`, misaligned
  access).

**Tests.** All in subprocesses.

- Escaped R error: `crash-<sha1>` whose bytes equal the input, the
  diagnostic, exit 77; oracle the fixture's known input and SHA-1 (zufuzz's
  `digest`), in `tests/testthat/test-bridge.R`.
- Native crashes: the NULL-dereference, `SIGILL` and `SIGBUS` fixtures each
  produce `crash-<sha1>`, with and without the wrapper's
  `R_NO_SEGV_HANDLER`; oracle the artifact on disk and the exit status, in
  `tests/testthat/test-signals.R`.
- Hangs: both hang fixtures produce `timeout-<sha1>` under `-timeout=2`, in
  `tests/testthat/test-signals.R`.
- `SIGINT` stops the child cleanly, in `tests/testthat/test-signals.R`.
- Unguided baseline: `-runs=100` with nothing instrumented exits 0 with the
  "no interesting inputs" warning visible, in
  `tests/testthat/test-bridge.R`.
- Re-exec: `-fork=1 -ignore_crashes=1 -runs=2000` over the error fixture
  keeps going and produces several artifacts; `-jobs=2` and
  `-minimize_crash=1` re-exec through the wrapper; oracle the artifacts and
  the wrapper path in libFuzzer's log, in `tests/testthat/test-reexec.R`.
- The `quit()` harness: what it does is recorded and tested, in
  `tests/testthat/test-bridge.R`.

**Exit criteria.**

- Every **Tests.** line passes on the full profile's Ubuntu and macOS legs,
  and was seen to fail.
- A dispatched step-20 gctorture run is green on the pull request's last
  commit.
- If `-fork` / `-jobs` cannot be made to re-exec, the claim is dropped (in
  zufuzz's design) rather than shipped.

**Design.** zufuzz [§4 In-process][d4], [§4 Signals][d4sig],
[§4 Timeouts, memory, interrupts][d4time], [§4 Unguided baseline][d4base].

**Done (2026-12-09).** Every **Tests.** line is a test in the file it
names, plus `test-wrapper.R` for the wrapper's quoting; `-fork` and `-jobs`
re-execute, so no claim is dropped. Deviations, each with its reason in
[design.md](design.md), "Decisions taken in this repository":

- The dispatch from `fuzz(engine = "libfuzzer")` did not exist in zufuzz;
  it is pedrobtz/zufuzz#104, which this stage's pull request needs merged
  before its CI can install a zufuzz that reaches the companion.
- The `SIGILL` fixture is an undefined instruction (`ud2` on x86-64,
  `udf #0` on arm64), not `__builtin_trap()`, which is `brk` on arm64 and
  raises `SIGTRAP`. The `SIGBUS` fixture reads a page of a mapping past the
  end of its truncated file, not a misaligned address: x86-64 and arm64
  both allow misaligned ordinary loads.
- The `-fork` test runs without `-seed` (every forked job would get the
  same one) and with a dictionary, and asserts three or more distinct
  crashes rather than a fixed set.
- The roadmap's "seen failing" for the hang fixtures and the `quit()`
  harness was shown by changing the fixture (no hang; returning instead of
  quitting): the behaviour they pin is libFuzzer's, with nothing in the
  bridge to break but the signal reset, which the crash and `SIGINT` tests
  already show.
- `gctorture.yml` takes a `step` input on dispatch, so the step-20 run the
  exit criteria ask for can be dispatched.

## Stage E2 — In-process sidecars, fingerprint gate, per-input controls

**Issue.** [#4](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/4),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** E1.

**CI.** `quick`.

**Goal.** The companion's findings carry the same sidecars and
fingerprints as zufuzz's other engines, and the per-input controls work
in-process.

**Work.**

- The bridge honours `ZUFUZZ_EXPECT_FINGERPRINT`: on a mismatch the
  callback returns normally.
- `before_each`, `rng_seed`, `gc_torture` in the in-process callback.
- `coverage_out` from an `atexit` handler, as an extra on top of zufuzz's
  run-once report.
- `-minimize_crash` acceleration wired into zufuzz's `minimize()` (a zufuzz
  pull request).

Deviations (2026-12-09):

- `coverage_out` is not written from an `atexit` handler. libFuzzer ends a
  timeout, a native crash, an OOM and an interrupt with `_Exit()`, and a
  finding is the bridge's `abort()`, so no exit handler runs on the paths
  the test below names. The bridge keeps the campaign's sums and has zufuzz
  rewrite the report whenever they change; zufuzz's design §6 records the
  decision, and the refusal of `coverage_out` under `-fork`, `-jobs` and
  `-merge`.
- The gate and the per-input controls needed no bridge code: zufuzz's
  `run_input()` (E1) already applies them, so the stage adds their tests.
- The AFL++ half of the cross-engine test runs on a new `afl-engine` job
  in `R-CMD-check.yaml`, AFL++ from apt as in zufuzz; elsewhere it skips.
- zufuzz's side is [pedrobtz/zufuzz#105](https://github.com/pedrobtz/zufuzz/pull/105).

**Tests.** All in subprocesses.

- Fingerprint gate: a two-error fixture aborts only on the expected error;
  oracle the fixture's two known fingerprints, in
  `tests/testthat/test-gate.R`.
- `rng_seed` and `gc_torture` behave in-process as in zufuzz Stage 4;
  oracle zufuzz's run-once results on the same inputs, in
  `tests/testthat/test-controls.R`.
- `coverage_out` is written on the finding and timeout exit paths, not only
  on a clean exit; oracle zufuzz's run-once `coverage_out` over the same
  inputs, in `tests/testthat/test-coverage.R`.
- Cross-engine fingerprint: one finding's fingerprint is the same under the
  companion, AFL++ and `replay()`, in `tests/testthat/test-gate.R`.

**Exit criteria.**

- Every **Tests.** line passes on the quick profile and was seen to fail.

**Design.** zufuzz [§4 R-level determinism aids][d4det],
[§6][d6], [§8][d8], [§9][d9].

## Gate A — Bridge viable in R

**Issue.** [#5](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/5),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** E2.

**CI.** `full — the evidence is the macOS leg and an ASan-preloaded Linux
run, neither of which the quick profile has.`

**Goal.** Evidence, not code: the bridge works in R on both platforms, so
E3 and zufuzz's companion-dependent stages can build on it.

**Work.**

- Run every E1–E2 fixture on Ubuntu (GCC) and macOS (Apple clang), and on
  Linux with and without `LD_PRELOAD` of an ASan runtime.
- Run 10 000 consecutive escaped errors under `-fork=1 -ignore_crashes=1`
  and measure memory.
- Record the result here and in zufuzz's roadmap.

**Tests.**

- Platform equality: each E1–E2 fixture's outcome on macOS and on Linux
  with ASan preloaded equals its outcome on plain Linux, in
  `tests/testthat/test-gate-a.R`, on those legs.
- Leaks: memory after 10 000 escaped errors grows by no more than
  libFuzzer's own reporting accounts for, in a script under `tools/` whose
  output is recorded here.

**Exit criteria.**

- Both tests pass on the full profile. If the signal or unwind strategy
  fails on a platform, that platform is dropped from the companion rather
  than worked around in user documentation; zufuzz itself is unaffected.

**Design.** zufuzz [§4 Signals][d4sig], [§16][d16] items 1, 3, 5, 6.

**Result (2026-12-10): passed, no platform dropped.** Full profile on
[#19](https://github.com/pedrobtz/zufuzz.libfuzzer/pull/19) at `4673692`
([platforms](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48440563183),
[R-CMD-check](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48440563261),
[native-checks](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48440563445)).

- **Platform equality** (`test-gate-a.R`, 23 E1–E2 cases): every case's
  outcome equals plain Linux's on Ubuntu (GCC 13, R 4.6.2 and oldrel),
  macOS (Apple clang, arm64, R-CMD-check's leg and platforms'), the
  CRAN-like containers, and Ubuntu with gcc's `libasan.so` in
  `LD_PRELOAD`. The signal reset holds everywhere: native SIGSEGV, SIGILL
  and SIGBUS with and without R's handler are `crash-` artifacts, hangs
  `timeout-`, Ctrl-C exit 72; unwind protection holds for an escaped
  error, an error outside the target, a restart and `quit()`.
- **Deviation found and fixed, #20:** under any sanitizer runtime (the
  preload, and R built with ASan in the asan jobs) libFuzzer's leak
  detection ran nearly every R input twice, so `before_each`, `rng_seed`,
  `gc_torture` and `coverage_out` differed from run-once (E2's own tests
  failed on both asan jobs, which E2's quick tier never ran). The
  companion now passes `-detect_leaks=0` first (design, 2026-12-10).
- **Leaks** (`tools/gate-a/memory.R`, the `-fork` parent over escaped
  errors under `-fork=1 -ignore_crashes=1`, limit 1 MiB plus libFuzzer's
  corpus, here empty):

  | Platform | Errors | Parent memory | Growth | Open fds | Time |
  | --- | --- | --- | --- | --- | --- |
  | Ubuntu, x86_64 (CI) | 10 000 | 87 936 KiB (VmRSS) | 0 KiB over 8 004 | 5 to 6 | 1 619 s |
  | macOS, arm64 (CI, full on a pull request) | 1 000 | 83 778 KiB (footprint) | 0 KiB over 794 | n/a | 226 s |
| macOS, arm64 (CI, [dispatch on `0970405`](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48450250818)) | 10 000 | 83 714 KiB (footprint) | 0 KiB over 8 024 | n/a | 1 618 s |
| Ubuntu, x86_64 (same dispatch) | 10 000 | 88 008 KiB (VmRSS) | 0 KiB over 8 005 | 5 | 1 989 s |
  | macOS, x86_64 (a maintainer's Mac) | 10 000 | 77 092 KiB (footprint) | 4 KiB over 8 016 (0.5 B an error) | n/a | 5 210 s |

  macOS's 10 000 in CI runs on a dispatch of `platforms.yaml`, which
  needs the workflow on `main` (design, 2026-12-10); the first, on the
  merge commit, is in the table. A parent leaking
  64 KiB a second failed the script (5 336 KiB over 161 errors).

## Stage E3 — Preload object and Configuration B

**Issue.** [#6](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/6),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** Gate A.

**CI.** `quick`. The sanitized evidence is zufuzz's Docker image (zufuzz
Stage 10), not a leg here. Changed 2026-12-10: Configuration B's
evidence is the Ubuntu job of `platforms.yaml` here, in the quick
profile; the image is Stage 10's (deviation below).

**Goal.** A target package built with sanitizers can be fuzzed under the
companion on stock R, with libFuzzer's sancov definitions ahead of the ASan
runtime's.

**Work.**

- Build `zufuzz_preload.so` (libFuzzer plus bridge glue, linked with
  `-fsanitize=address` when requested).
- `preload_path()`, exported and documented.
- zufuzz's `fuzz_file(env =)` sets `LD_PRELOAD` for the child
  (`DYLD_INSERT_LIBRARIES` on macOS, expected to hit SIP).
- The startup check on libFuzzer's `Loaded N modules (M inline 8-bit
  counters)` line.

**Tests.**

- `preload_path()` returns an existing object that defines the sancov
  callbacks; oracle `nm`, in `tests/testthat/test-preload.R`.
- Symbol order: with the preload, the target's callbacks bind to
  libFuzzer's definitions, shown by `M` exceeding the R site count in the
  startup line; zufuzz Stage 10's companion-path criteria in the Docker
  image. Since 2026-12-10: in `tests/testthat/test-preload.R` on the
  Ubuntu job of `platforms.yaml`, required there; the image is Stage 10's.
- The startup check warns when a sanitized configuration was requested and
  no native counters appeared, in `tests/testthat/test-preload.R`.

**Exit criteria.**

- zufuzz Stage 10's companion-path criteria pass in the Docker image.
  **Moved (2026-12-10) to zufuzz Stage 10's completion**, see the
  deviation below.
- Configuration B in this package's CI (replaces the criterion above
  here): on the Ubuntu job of `platforms.yaml`, quick profile, stock R
  with the preload ahead of clang's ASan runtime and a clang
  `-fsanitize=address,fuzzer-no-link` target gives libFuzzer two modules
  and more counters than R's sites, a `crash-` artifact of the heap
  overflow, and the same `SUMMARY:` line on the artifact's replay.
- `preload_path()` tests pass on the quick profile and were seen to fail.

**Design.** zufuzz [§10 Two ways to get a sanitized R process][d10cfg],
[§10 The symbol-resolution trap][d10trap].

**Deviation (2026-12-10).** E3's Docker criterion moves to zufuzz Stage
10's completion: the image is zufuzz's full-tier reference environment,
can be built only in CI (rocker is amd64-only), and installs the
companion's preload from `main`, so it is built after E3 merges. E3 shows
Configuration B with quick-tier evidence here instead. Decided by a
sub-agent asked to weigh the circular dependency, CI cost and the
roadmaps' intent; zufuzz's roadmap (Stage 10's status, companion E3)
records the same in pedrobtz/zufuzz#108. The "Symbol order" test's oracle
is the same line, read from the child on the Ubuntu leg rather than in the
image. zufuzz's `fuzz_file(env =)` work item landed there first (#108):
it judges a preloaded child, and passes `LD_PRELOAD` on as
`DYLD_INSERT_LIBRARIES` on macOS.

**Result (2026-12-10).**

- **Symbol order** (`test-preload.R`, an Ubuntu 24.04 container with
  stock R 4.3.3 and clang 18, then `platforms.yaml`): with
  `LD_PRELOAD=<preload>:libclang_rt.asan-x86_64.so`, libFuzzer reported
  `Loaded 2 modules (12 inline 8-bit counters)` against 5 R sites, and
  found the target's heap overflow on its seed; ASan alone gave `Loaded 1
  modules (5 ...)`, the runtime first the same, and the preload first
  without `verify_asan_link_order=0` stopped ASan at startup.
- **Found and fixed on the way:** with both copies of libFuzzer in the
  process (the preload's and the package's), interposition made the
  package's constructors and destructors act on the preload's globals: an
  ASan double free at exit. Linking the package `-Bsymbolic` fixed it, and
  then the bridge had to drive the preload's copy explicitly, through the
  main program's handle, since `RTLD_DEFAULT` from a `-Bsymbolic` object
  finds that object first (design, 2026-12-10).
- **macOS**: with SIP enabled (a maintainer's macOS 15), SIP removes
  `DYLD_INSERT_LIBRARIES` before R starts, as expected, and the preload
  does not drive. On GitHub's arm64 runner SIP is disabled, and dyld
  inserts the arm64 object into the arm64e `/bin/sh` Rscript starts R
  through, then ends the shell (status 2). `test-preload.R` logs the
  outcome with SIP's state and asserts the case it finds.
- **Configuration A on a clang-built R** cannot get native counters (the
  static runtime in R's executable precedes any preload); the startup
  check says so in the sanitizer jobs (`test-preload.R`'s sanitizer-only
  test). zufuzz's §10 is corrected in #108.

## Stage E4 — Assurance

**Issue.** [#7](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/7),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** E3.

**CI.** `quick`.

**Goal.** No new features. `.agents/assurance.md` is complete for the kinds
the package declares.

**Work.**

- Every required check wired, `alloc-failure` included; `mutation` and
  `fuzz` rows done or `n/a` with a reason.
- Every row of `.agents/assurance.md` filled: the artifact and sidecar
  boundary, the registered region as a long-lived object.
- The mutation survivors (if any) and native-coverage gaps read; the ones
  that are missing oracles filed as issues.

**Tests.** Whatever the gaps need; each new test names its oracle.

**Exit criteria.**

- `assurance.yml` green.
- Every remaining `gap #<issue>` closed or moved under "After 0.1.0" with a
  reason.

**Design.** The shared assurance rules; zufuzz [§14][d14].

**Outcome (2026-12-10).** analyzers is clang's static analyzer in
`libfuzzer.yaml` (#12; r-actions' reads C only), alloc-failure sweeps
`tools/alloc-exercise.R` (#13), and mutation mutates the bridge's R-free
core, moved to `src/bridge_core.cpp` for it, against `tools/bridge/driver`,
whose oracle is libFuzzer's own `ParseFlags()` and `PrintModuleInfo()`
(#14); decisions in the design. The driver found that the startup check
misjudged which processes run inputs (#23), a bug fixed here with its
tests rather than a feature. Of the native-coverage gaps, #25 is closed
here and #24 moved under "After 0.1.0". Mutation's first run killed 62
of 74 mutants (#27): `check_tee()` now drives `zflf_tee_copy()` through a
bad input descriptor, EINTR on reads and writes, a write that returns 0
and short writes, scripted through the driver's own `read()` and
`write()`, killing the six non-equivalent survivors (and one of those
first read as equivalent); the run after kills 69, and the five left are
equivalent.

## Stage E5 — Full CI

**Issue.** [#8](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/8),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** E4.

**CI.** `full` (always).

**Goal.** No new features. The full r-actions profile is green on the
default branch's code.

**Work.**

- Run the full profile (`full-ci` label) and fix what it finds: valgrind,
  ASan, the Linux and macOS legs, `nosuggests`, `nold`, cran-special
  (whose compiled-code NOTEs about `abort` and stderr are expected, design
  §13).
- Dispatch gctorture at step 20 on the branch and fix what it finds.

**Tests.** Each fix carries its test.

**Exit criteria.**

- A full-profile run green on the pull request, a dispatched one green on
  the merge commit, and a dispatched step-20 gctorture run green on the
  pull request's last commit.

**Design.** zufuzz [§13][d13].

**Outcome (2026-12-10).** The full set, dispatched on `main` at 8739d6c
before any change, was green but for one job: `sanitizers / asan
(gcc-asan)` failed at `test-preload.R`'s reason check (#28). The bridge
was right (the sancov callbacks resolve to the `libasan.so.8` the r-hub
gcc-asan image's `R` and `Rscript` put in `LD_PRELOAD`); the test's
oracle, `sancov_definer()`, read only R's executable and what it needs.
It now searches `LD_PRELOAD` in between, as ld.so does, with its own
test. E4 had run on the quick profile, which has no ASan containers.
The pull request's full profile was then green on every leg (R CMD
check on macOS, Ubuntu release and oldrel, nosuggests, nold, the gcc16,
clang and clang23 containers and the AFL++ leg; UBSan and ASan with gcc
and clang, valgrind, LTO, rchk, `-fanalyzer`, cran-special, vendor;
platforms on macOS and Ubuntu; libfuzzer; coverage), and so were
gctorture at step 20 (dispatched), alloc-failure and mutation
(dispatched on 8739d6c). cran-special's compiled-code findings are the
excused `compiled code` warning, as designed. After the merge, the full
set dispatched on the merge commit f90bdd0 was green:
[R-CMD-check](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48483861931), [native-checks](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48483866953),
[platforms](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48483873256), [libfuzzer](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48483879015),
[alloc-failure](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48483883942), [mutation](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48483888877) and
[coverage](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/runs/48483893984).

## Stage E6 — v0.1.0 readiness

**Issue.** [#9](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/9),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** E5; zufuzz's [Stage 9][z9] (the comparison forwarding,
below under Owned elsewhere).

**When.** 2026-12-10: E6 runs inside zufuzz's [Stage 20][z20], after
zufuzz's Stage 9 has landed its comparison forwarding here, so 0.1.0 is
tagged once on a final feature set (zufuzz [design §13][d13]).

**CI.** `full` (always).

**Goal.** zufuzz.libfuzzer 0.1.0 is released on r-universe and installs
the way zufuzz tells users to install it. There is no CRAN submission and
no `cran-comments.md`.

**Work.**

- `Version: 0.1.0` and the matching `NEWS.md` heading.
- `urlchecker::url_check()` and `spelling::spell_check_package()` clean.
- Drop `Remotes:` if zufuzz is on CRAN by then; otherwise zufuzz must be
  resolvable from the universe (zufuzz [design §13][d13]).
- Tag `0.1.0` on the release commit and publish the GitHub release
  `zufuzz.libfuzzer 0.1.0` with the `NEWS.md` section.
- Add the package to `pedrobtz/pedrobtz.r-universe.dev`'s `packages.json`
  (`"branch": "*release"`, as the other entries).

**Tests.** No new behaviour.

**Exit criteria.**

- A full-profile r-actions run green on the merge commit.
- The r-universe build of 0.1.0 is green on Linux and macOS.
- On a clean machine, `install.packages("zufuzz.libfuzzer", repos =
  c("https://pedrobtz.r-universe.dev", getOption("repos")))`, the repository
  in zufuzz's `Additional_repositories`, installs it and zufuzz's
  `engines()` reports it. This is the check zufuzz's
  [Stage 20][z20] relies on.

**Design.** zufuzz [§13][d13].

## Stage E7 — Review

**Issue.** [#10](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/10),
sub-issue of
[v0.1.0](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1).

**Depends on.** E6.

**CI.** `full` (always).

**Goal.** No new features. The release is reviewed once, by
`pkg-critical-review` (code, tests and style). There is no CRAN review,
since the package is never submitted.

**Work.**

- Run `pkg-critical-review`. Its blocking and required findings become
  sub-issues of the Review issue and are fixed together in one pull request
  that closes each of them.

**Tests.** Each fix carries its test.

**Exit criteria.**

- Every blocking and required review issue closed, `NEWS.md` reflecting any
  user-visible fix, and a full-profile run green on the default branch.
  A fix after 0.1.0 is tagged ships as 0.1.1 through the same release path.
- No pull request closes the Review issue; the review skill does.

**Design.** zufuzz [§15][d15].

## Owned elsewhere

- **Comparison forwarding** (`__sanitizer_weak_hook_memcmp` and friends,
  synthetic `pc` per site) is code in this package's bridge, but its stage
  is zufuzz's [Stage 9][z9], which depends on E2 and holds the exit
  criteria. It landed here on 2026-12-10, in the pull request linked from
  zufuzz's #26: `zflf_forward_cmp()` in the R-free core, the hook in
  `bridge.cpp`, the four fixtures and Gate B's nested prefix in
  `tests/testthat/test-compare.R`, and the libFuzzer tables in
  `tools/bridge/driver`.
- **zutoml under the companion** is zufuzz's Stage 17, after E3.

## After 0.1.0

- **Track N — Native coverage feasibility** (can start after E1; does not
  block 0.1.0). Run in zufuzz's Docker image on the fixture package (a
  `.Call` wrapper with several branches and a heap overflow behind a 4-byte
  magic prefix): build with `-fsanitize=address,fuzzer-no-link`; run under
  both companion configurations with the preload; assert `M` exceeds the R
  site count; show R counters constant while native features grow; solve
  the magic prefix through native `trace-cmp`; confirm the overflow's
  artifact replays to the same `SUMMARY:` line; record toolchain
  requirements (Clang version, `compiler-rt`, what GCC-built targets do,
  whether Apple clang can work). Use `ZUFUZZ_LIBFUZZER_LIB` to test an
  ABI-matched clang build against the vendored one. Decide: support native
  coverage as a documented feature in 0.2, or restrict it to the Docker
  image. No experimental code becomes a package dependency. Design: zufuzz
  [§10][d10], [§16][d16] item 7.
- **The startup check's system-call failures** (#24): `pipe()`, `dup()`,
  `dup2()` and `pthread_create()` failing in `zflf_tee_start()`, `dup()`
  in `driver_help()`, `realpath()` in `zflf_is_executable()`. Moved here
  at E4 (2026-12-10): on each the check turns itself off and the campaign
  runs as without it, so the worst outcome is a missing advisory line, not
  a wrong result; the oracle needs a fault-injection shim the suite does
  not have.
- An R-level custom mutator API, behind the bridge's
  `LLVMFuzzerCustomMutator` / `LLVMFuzzerCustomCrossOver` hooks (design §4):
  0.2, per zufuzz [§2][d2] "0.1.0 excludes".

## Blocking open questions

None. The last one, how r-universe resolves `Depends: zufuzz` before
zufuzz is on CRAN, was answered 2026-12-10 in zufuzz's
[design §13][d13] ("Release order of the two packages"): zufuzz enters `pedrobtz.r-universe.dev` from its default
branch, moving to `*release` at its 0.1.0 tag, with the `packages.json`
edit in zufuzz's Stage 20 at the latest.

[zrm]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/roadmap.md#companion-track--zufuzzlibfuzzer
[z9]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/roadmap.md#stage-9--comparison-tracing-companion-engine
[z20]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/roadmap.md#stage-20--v010-readiness
[d2]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#010-excludes
[d4]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#in-process-the-zufuzzlibfuzzer-companion-linux-and-macos
[d4sig]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#signals-the-r-specific-trap
[d4time]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#timeouts-memory-interrupts
[d4det]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#r-level-determinism-aids
[d4base]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#unguided-baseline
[d6]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#6-coverage-representation
[d8]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#8-corpus-artifacts-metadata
[d9]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#9-reproduction-findings-minimization
[d10]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#10-native-code-sanitizers-native-coverage
[d10cfg]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#two-ways-to-get-a-sanitized-r-process-linux-first
[d10trap]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#the-symbol-resolution-trap-why-atheris-ships-asan_with_fuzzerso
[d13]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#13-packaging-constraints
[d14]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#14-validation-and-gates
[d15]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#15-architecture-and-implementation-map
[d16]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#16-open-items-to-verify-empirically-not-assumptions
