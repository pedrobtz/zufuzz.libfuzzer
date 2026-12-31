# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working
with code in this repository.

## Shared conventions

The portfolio’s shared rules (`workflow`, `r-package`, `ci`,
`native-code`, `correctness`, `assurance`) come from the
[r-skills](https://github.com/pedrobtz/r-skills) plugin’s `rules/`,
loaded at session start because of the marker above. Never copy them
here. Where this file and a shared rule disagree, this file wins for
this package. Cloud sessions do not load the plugin and run without
them.

## What this is

zufuzz.libfuzzer is the in-process libFuzzer engine of
[zufuzz](https://github.com/pedrobtz/zufuzz), for Linux and macOS.
zufuzz, the CRAN package, owns instrumentation, the counter region, the
data provider, sidecars, replay, minimization and the launcher; this
companion owns everything a CRAN package may not contain: vendored
libFuzzer, `bridge.cpp` around `LLVMFuzzerRunDriver`, the signal reset,
unwind protection, `abort()` on an escaped R error behind the
fingerprint gate, the re-exec wrapper for
`-fork`/`-jobs`/`-minimize_crash`, and the preload object. Its only R
export is
[`preload_path()`](https://pedrobtz.github.io/zufuzz.libfuzzer/reference/preload_path.md);
users reach it through zufuzz’s `fuzz(engine = "libfuzzer")` and
`fuzz_file()`. It is distributed through r-universe and never submitted
to CRAN. It depends on zufuzz (from E0) and on nothing else at run time.

The design is not in this repository. It is part of zufuzz’s
[`.agents/design.md`](https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md);
[`.agents/design.md`](https://pedrobtz.github.io/zufuzz.libfuzzer/.agents/design.md)
here is a pointer to the sections that apply, plus the decisions already
fixed for this package. A decision about the companion is made and
recorded in zufuzz’s design. It outranks this file: `CLAUDE.md` orients,
the design doc decides.

## Current state

Stages E0, E1 and E2 of
[`.agents/roadmap.md`](https://pedrobtz.github.io/zufuzz.libfuzzer/.agents/roadmap.md)
are done (2026-12-09): libFuzzer vendored from LLVM 18.1.8 and linked
into the shared object, and the bridge that runs a campaign:
`Rscript harness.R corpus/` with `fuzz(engine = "libfuzzer")` is a
libFuzzer campaign, its findings libFuzzer’s `crash-`/`timeout-`
artifacts, and `-fork`, `-jobs` and `-minimize_crash` re-execute through
the wrapper. It needs zufuzz’s dispatch to the companion
(pedrobtz/zufuzz#104). E2 tests the fingerprint gate and the per-input
controls in-process, writes `coverage_out` during a campaign, and gave
zufuzz’s `minimize()` its `-minimize_crash` accelerator (zufuzz’s side
in the zufuzz pull request the roadmap names). Gate A (2026-12-10)
compares every E1-E2 fixture’s outcome on macOS and on Linux with ASan
preloaded against plain Linux’s, and measures a `-fork` parent’s memory
over 10 000 escaped errors; its results are in the roadmap. E3
(2026-12-10) adds
[`preload_path()`](https://pedrobtz.github.io/zufuzz.libfuzzer/reference/preload_path.md)
and Configuration B: the preload object ahead of the ASan runtime, and
the startup check on libFuzzer’s “Loaded N modules” line; its Docker
criterion moved to zufuzz Stage 10 (roadmap, deviation). E4 (2026-12-10)
completes `.agents/assurance.md`: clang’s static analyzer, alloc-failure
and mutation are wired, and the bridge’s R-free core is tested against
libFuzzer itself (`tools/bridge/driver`). E5 (Full CI) is done
(2026-12-10). zufuzz’s Stage 9 landed its comparison forwarding here
(2026-12-10). E6 waits for zufuzz’s Stage 20, which it runs inside,
after zufuzz’s Stage 9 lands its comparison forwarding here (zufuzz
design §13). `DESCRIPTION` has `Depends: zufuzz` with
`Remotes: pedrobtz/zufuzz` while zufuzz is not on CRAN.

## Versions and dependents

The current version’s parent issue is
[\#1](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1) for
`v0.1.0`. Sibling packages that depend on this one: zufuzz, in
`Suggests` with
`Additional_repositories: https://pedrobtz.r-universe.dev` (design §13).
zufuzz’s Gate B (engine half), Stages 9, 10, 12, 17 and 20 wait on
stages here; zufuzz’s roadmap names which.

## Commands

`R CMD INSTALL` runs
[`configure`](https://pedrobtz.github.io/zufuzz.libfuzzer/configure),
which writes `src/Makevars` from
[`src/Makevars.in`](https://pedrobtz.github.io/zufuzz.libfuzzer/src/Makevars.in);
`cleanup` removes it and the objects under `src/libfuzzer/`. To link an
external libFuzzer instead of the vendored one, set one of these at
install time (design §13):

``` sh
ZUFUZZ_CLANG=clang R CMD INSTALL .              # clang's libclang_rt.fuzzer archive
ZUFUZZ_LIBFUZZER_LIB=/path/libFuzzer.a R CMD INSTALL .
```

On Debian and Ubuntu clang’s archive is in `libclang-rt-<version>-dev`.

`tools/vendor/verify` checks `src/libfuzzer/` against the pinned release
(`--canary` proves it can fail); `tools/vendor/update <tag> <commit>`
re-vendors (see Vendored native code). Run verify after touching the
tree.

The tests that run campaigns start them in child processes, which load
both packages from the library: run `R CMD INSTALL .` before
`devtools::test()`, or they skip as “older than the code under test”.
`R CMD INSTALL` reuses the objects under `src/libfuzzer/`, so it is
quick after the first build. A campaign by hand, from a scratch
directory with a `corpus/`:

``` sh
ZUFLF_TEST_PRELUDE=$PWD/tests/testthat/fixtures/prelude.R \
  Rscript --vanilla tests/testthat/fixtures/harness-error.R corpus -runs=100
```

The step-20 gctorture run a `full` stage asks for is a dispatch with an
input: `gh workflow run gctorture.yml --ref <branch> -f step=20`.

Gate A’s leak measurement, from the package root once both packages are
installed (about 0.6 s an error on macOS; `PASS` or `FAIL` last, exit 1
on `FAIL`):

``` sh
Rscript tools/gate-a/memory.R 10000 memory.tsv
```

The bridge’s R-free core against libFuzzer, outside R (ASan and UBSan by
default; `ZFLF_DRIVER_RUNS` and `ZFLF_DRIVER_SEED` change the cases),
and clang’s static analyzer over the package’s C++ (it needs `clang++`
and R’s headers):

``` sh
make -C tools/bridge driver && tools/bridge/driver
sh tools/ci/analyze.sh
```

`R_ENABLE_JIT=0 Rscript tools/alloc-exercise.R` is the alloc-failure
workload; run it once by hand after changing it (no output but
libFuzzer’s help means it passed).

`sh tools/ci/libfuzzer-linux.sh` is the Linux build gate CI runs
(`libfuzzer.yaml`): GCC with R’s default flags and with
`-Wall -pedantic`, warning-free, the interface checked with `nm`, then
the `ZUFUZZ_CLANG` override. It needs Linux, GCC as R’s compiler, clang
with its runtime archives, and zufuzz installed; on macOS run it in an
`ubuntu:24.04` container with `r-base-dev`, `clang` and
`libclang-rt-18-dev`.

## Architecture

Grows with the stages; zufuzz’s design §15 (“File responsibilities”, the
`zufuzz.libfuzzer` table) has the plan.

- [`src/libfuzzer/`](https://pedrobtz.github.io/zufuzz.libfuzzer/src/libfuzzer)
  is libFuzzer, vendored (see Vendored native code).
  [`configure`](https://pedrobtz.github.io/zufuzz.libfuzzer/configure)
  lists its `.cpp` files into `OBJECTS`, or, under an override, compiles
  none of them and puts the archive in `PKG_LIBS`.
- [`src/bridge.cpp`](https://pedrobtz.github.io/zufuzz.libfuzzer/src/bridge.cpp)
  is the bridge. `zflf_run_driver` registers zufuzz’s counter region
  (through `R_GetCCallable()`) with `__sanitizer_cov_8bit_counters_init`
  and a PC table of the counters’ addresses, resets six signals to
  `SIG_DFL` and reports which had a handler, and calls
  `LLVMFuzzerRunDriver`. Its callback copies each input into a `RAWSXP`
  and calls zufuzz’s `run_input()` under `R_UnwindProtect()` and
  `R_tryCatchError()`, and `abort()`s when that reports a finding, when
  an R error escapes it, or when R unwinds out of it. With
  `coverage_out` (E2) it also keeps the campaign’s counter sums,
  saturating at 255, and calls zufuzz’s `coverage(hits)` before the
  driver starts, after each input that changes them, and before aborting
  on a finding. Since zufuzz’s Stage 9 it installs `zflf_cmp_hook()`
  with zufuzz’s `zufuzz_set_cmp_hook()` after registering the region,
  and resolves libFuzzer’s comparison hooks from the engine in use (its
  own, or the preloaded one). E0’s internal probes are still there
  (`zflf_driver_help`, `zflf_help_flags`, `zflf_region_size`,
  `zflf_global_symbol`, `zflf_libfuzzer_source`). It declares
  libFuzzer’s interface itself rather than including its headers.
- [`src/bridge_core.cpp`](https://pedrobtz.github.io/zufuzz.libfuzzer/src/bridge_core.cpp)
  is the bridge’s R-free core (E4): the coverage sums, the Loaded-line
  parser, the model of which processes run inputs, the tee’s copy loop,
  and `zflf_forward_cmp()`, which turns a zufuzz comparison hint into a
  libFuzzer hook call (a byte pair padded with zeros to the longer
  length, at most 64 bytes; an equal pair dropped; `pc` the region base
  plus the site), hidden symbols with no R header.
  [`tools/bridge/driver.cpp`](https://pedrobtz.github.io/zufuzz.libfuzzer/tools/bridge/driver.cpp)
  tests it against the vendored libFuzzer’s own `ParseFlags()` (it
  includes `FuzzerDriver.cpp`), `PrintModuleInfo()` and comparison
  tables (TORCW, MMT, TORC8, read after the real hooks); `mutation.yaml`
  mutates it against that driver.
- [`R/fuzz_libfuzzer.R`](https://pedrobtz.github.io/zufuzz.libfuzzer/R/fuzz_libfuzzer.R)
  is `libfuzzer_engine()`, the internal function zufuzz’s
  `fuzz(engine = "libfuzzer")` finds by name and calls with `run_input`,
  the libFuzzer arguments, the harness path and the wrapper path; it
  writes the re-exec wrapper (`write_wrapper()`) and makes it `argv[0]`.
- [`src/preload.cpp`](https://pedrobtz.github.io/zufuzz.libfuzzer/src/preload.cpp)
  is the glue of `zufuzz_preload` (`.so`, `.dylib` on macOS), which
  `src/Makevars.in` links from the same libFuzzer objects without R, and
  [`src/install.libs.R`](https://pedrobtz.github.io/zufuzz.libfuzzer/src/install.libs.R)
  installs under `preload/`;
  [`R/preload.R`](https://pedrobtz.github.io/zufuzz.libfuzzer/R/preload.R)
  is
  [`preload_path()`](https://pedrobtz.github.io/zufuzz.libfuzzer/reference/preload_path.md).
  The bridge’s `zflf_resolve_engine()` drives the libFuzzer the global
  scope resolves (the preload’s when one is loaded), and its startup
  check reads libFuzzer’s “Loaded” line through a pipe on fd 2 (E3).
- [`R/zzz.R`](https://pedrobtz.github.io/zufuzz.libfuzzer/R/zzz.R) loads
  the shared object in `.onLoad()` with `library.dynam(local = FALSE)`
  (from `src/`, under
  [`pkgload::load_all()`](https://pkgload.r-lib.org/reference/load_all.html))
  and keeps its registered routines; `native()` looks one up.
  [`R/probe.R`](https://pedrobtz.github.io/zufuzz.libfuzzer/R/probe.R)
  wraps the probes.

## Invariants that are easy to break

Fixed by the design before any code exists:

- **`src/libfuzzer/` is never patched.** Every workaround goes in the
  bridge, which uses libFuzzer’s documented interface only
  (`LLVMFuzzerRunDriver`, the sancov registration calls, the
  `__sanitizer_weak_hook_*` symbols). That is what keeps an external
  `libFuzzer.a` a link-time swap.
- **No R `longjmp` crosses libFuzzer’s C++ frames.** The callback runs
  the R closure under `R_UnwindProtect` / `R_tryCatch`.
- **The shared object loads with `local = FALSE`**, or a target package
  loaded later cannot resolve the sancov callbacks (design §10).
- **Dependencies point downward only**: this package calls zufuzz (the
  counter region through `R_GetCCallable()`), never the reverse.
- **Anything that can kill the process runs only in a subprocess test**,
  never in the testthat process.

Established by E0:

- **No `useDynLib()` in `NAMESPACE`.** It would load the object
  `RTLD_LOCAL`; `.onLoad()` loads it, and the `.Call`s go through
  `native()`, since `R_forceSymbols()` refuses names. `test-build.R`
  checks the symbols are global with `dlsym(RTLD_DEFAULT)`.

- **Under `load_all()`, `.onLoad()` loads a copy of `src/`’s object**,
  as pkgload does: macOS never unloads an image with thread-locals, and
  libFuzzer has them, so a rebuilt object at the same path would be
  shadowed by the old one.

- **The bridge declares libFuzzer’s interface itself** and includes
  nothing from `src/libfuzzer/` but `FuzzerFlags.def`, read as data for
  the help oracle. A call into libFuzzer’s internals would break the
  external-archive build.

- **Compiler noise from the vendored tree is silenced per object** in
  `src/Makevars.in`, with the reason beside each flag:
  `-Wno-unused-result` (FuzzerIOPosix), `-Wno-nonnull` (FuzzerMutate),
  `-Wno-address` (FuzzerLoop), all GCC’s. A new warning fails
  `libfuzzer.yaml`; add a flag for that object with its reason, never a
  global one, never a patch.

- **`FuzzerTracePC.o` is compiled with `-fno-sanitize=all`.** GCC 15
  under any `-fsanitize=` declares `__sanitizer_cov_trace_switch` as a
  builtin with another signature, and libFuzzer’s definition is then an
  error (seen in the sanitizer jobs, 2026-12-09; no LLVM release up to
  21 changes the definition). `src/Makevars.in` has the rule.

- **`MemMemTable::Get()` copies zero bytes from `nullptr`**
  (FuzzerTracePC.h, the `-Wnonnull` above). UBSan’s `nonnull-attribute`
  can report it once a campaign runs with `-use_memmem`; it is
  upstream’s and harmless. Established by E1:

- **zufuzz owns everything an engine shares; the bridge owns the
  process.** The target call, the fingerprint gate, the diagnostic and
  the sidecar are zufuzz’s `run_input()`; the bridge only decides to
  `abort()`. zufuzz builds the libFuzzer arguments and names the
  wrapper; this package writes it. Never copy zufuzz’s sidecar or
  fingerprint code here.

- **A finding is `abort()`, always.** libFuzzer’s SIGABRT handler writes
  `crash-<sha1>` and exits 77; an R
  [`quit()`](https://rdrr.io/r/base/quit.html) in a target reaches
  libFuzzer’s `atexit` handler instead (“fuzz target exited”, also a
  `crash-` and 77). No R code in a campaign may return to the driver
  after an R error or a jump: R_UnwindProtect’s clean-up aborts rather
  than continue the unwind through libFuzzer’s frames.

- **The signal reset is what makes native crashes artifacts.** libFuzzer
  18’s `SegvHandler` calls an upstream `SA_SIGINFO` SIGSEGV handler
  *instead of* its own, and leaves SIGILL, SIGBUS, SIGINT, SIGUSR1 and
  SIGUSR2 to any existing handler, so with R’s handlers in place a crash
  ends in R’s “caught segfault” with no artifact and Ctrl-C only sets
  R’s interrupt flag. `test-signals.R` runs each crash with and without
  `R_NO_SEGV_HANDLER`; removing the reset turns the “with” half red.

- **The sancov registration calls go to this object’s own definitions.**
  A sanitizer runtime loaded before the package (clang’s ASan in R’s
  executable, GCC’s `libasan`) defines
  `__sanitizer_cov_8bit_counters_init` and `__sanitizer_cov_pcs_init` as
  weak no-ops, and ELF resolves a plain call to them, so the counters
  went to the sanitizer and libFuzzer saw no module. `zflf_own_symbol()`
  looks them up with `dlsym()` on the package’s own handle;
  `test-bridge.R`’s module test was red on the ASan legs without it.

- **“Had a handler” is what a fresh R has, sanitizers included.** ASan
  and UBSan install SIGSEGV and SIGBUS handlers at startup, so the tests
  compare the bridge’s report with `startup_handlers()`, read by
  `sigaction()` in a child, not with a fixed list; only R takes SIGILL,
  which is how they tell `R_NO_SEGV_HANDLER` was set.

- **The driver runs once per process** (`zflf_started`): libFuzzer’s
  state is global, and only `-help=1` returns.

- **The wrapper is argv\[0\], by absolute path, and sets
  `R_NO_SEGV_HANDLER=1`.** libFuzzer joins a re-executed command without
  quoting (`Command::toString()`), so a working directory, corpus or
  flag value containing whitespace breaks `-fork`, `-jobs` and
  `-minimize_crash`; the wrapper’s own contents are quoted
  (`shell_quote()`).

- **`.zufuzz/` is relative to the working directory**, as zufuzz’s
  default artifact directory is: a campaign writes its wrapper under
  `.zufuzz/bin/`, and `-jobs` writes `fuzz-<n>.log` beside it. Tests run
  each campaign in a directory of its own. Established by E2:

- **`coverage_out` is rewritten when the sums change, never from an exit
  handler.** libFuzzer zeroes the region before each input, and ends a
  timeout, a native crash, an OOM and an interrupt with `_Exit()`; an
  `atexit` writer would miss every path but `-runs`. zufuzz’s design §6.

- **The gate and the per-input controls are zufuzz’s `run_input()`.**
  The bridge only returns when it returns FALSE; never re-implement them
  here.

- **`zflf_run_driver` takes three arguments**: argv, `run_input` and
  `coverage` (a function or NULL).

Established by Gate A:

- **argv\[1\] is `-detect_leaks=0`** (`driver_argv()`). Never drop it:
  under any sanitizer runtime libFuzzer would run each input R allocates
  in twice, and `before_each`, `rng_seed`, `gc_torture` and
  `coverage_out` would no longer match run-once (#20). A user’s later
  `-detect_leaks=1` wins, by design.
- **A quick-tier stage is not seen under ASan.** The asan jobs run only
  in the full profile; \#20 hid in E2 (quick) until Gate A’s full run.

Established by E3:

- **The package’s object is linked `-Bsymbolic` on Linux** (configure,
  when R’s C++ linker takes it). With the preload loaded the process has
  two copies of libFuzzer; interposed, the package’s constructors and
  destructors acted on the preload’s globals (an ASan double free at
  exit).
- **Look a symbol up in the global scope through
  `zflf_global_lookup()`** (the main program’s handle), never
  `dlsym(RTLD_DEFAULT)`: glibc resolves that in the caller’s scope, and
  under `-Bsymbolic` the object itself comes first, so it always answers
  with the package’s own copy.
- **The campaign runs on the libFuzzer the global scope resolves**
  (`zflf_resolve_engine()`): driver and both registration calls from
  that object’s own handle. It is the copy a target loaded later binds
  to, and the package’s own when nothing is preloaded, which keeps Gate
  A’s rule.
- **The preload uses nothing of R’s and defines nothing ASan
  intercepts.** `LD_PRELOAD` reaches `/bin/sh` and every tool R’s
  launcher runs, and ASan is preloaded after it with
  `verify_asan_link_order=0`, safe only while its interceptors are the
  first definitions. `test-preload.R` checks both.
- **The startup check’s pipe is put back at the first input**, in the
  main thread, and its reader joined, so stderr is never reordered; it
  is off in a parent that runs no input and under `-close_fd_mask` with
  bit 2. It writes with `fprintf`, never R, since it can run from an
  `atexit` handler.

Established by E4:

- **`src/bridge_core.cpp` includes no R header and nothing from
  `src/libfuzzer/`**, and its symbols are hidden. `tools/bridge/` builds
  it without R, and Mull mutates it there. Code that calls R stays in
  `bridge.cpp`.

- **Which processes run inputs is libFuzzer’s own decision**
  (`zflf_runs_inputs()`): flags parsed as `ParseFlags()` parses them,
  then `FuzzerDriver()`’s order of decisions. Values are `MyStol` cast
  to `int` (`std::stoul` for `-jobs` and `-workers`), and parsing stops
  once `-ignore_remaining_args` is set. Inputs that are all files run
  before `-fork` and `-merge` are looked at. A libFuzzer update
  re-checks it through `tools/bridge/driver`.

- **`zflf_run_driver()` raises nothing after it has allocated**: R
  errors first, then every native allocation, each freed if a later one
  fails, then the registration. clang’s analyzer cannot see a leak on a
  path that ends in `Rf_error()`, so keep that order by hand.

- **`NEWS.md`’s heading is `# zufuzz.libfuzzer 0.0.0.9000`**: R 4.6
  reads no entries under “(development version)” and `R CMD check` NOTEs
  it.

## Testing

- A campaign ends its process, so every test that starts one runs a
  fixture harness from `tests/testthat/fixtures/` in a child through
  `processx` (`helper-harness.R`: `run_harness()`, `campaign_dir()`,
  `run_driver_calls()`), in a directory of its own, and reads the exit
  status, stderr and `.zufuzz/artifacts/`. Each fixture’s finding is
  known in advance (the input `"zf"` and its SHA-1), so no test depends
  on the fuzzer finding anything by luck. `prelude.R` gives a fixture
  the test process’s library paths and, when the test process runs under
  gctorture, the same step for the campaign; tests whose budget a slowed
  input would break (the hangs, the re-exec runs) do not pass it on.
- Under a sanitizer job, `harness_env(wd = )` moves UBSan’s `log_path`
  into the campaign’s directory: libFuzzer prints each crash’s stack
  through the sanitizer runtime, so the fixtures’ expected crashes would
  otherwise read as reports. `run_harness()` fails on any
  `runtime error:` in that directory, so the children are still checked.
- The native fixtures (`fixtures/native.c`: NULL dereference, undefined
  instruction, a read past a truncated mapping, a busy loop) are
  compiled once per test process with `R CMD SHLIB`; they are never part
  of the package.
- `test-gate.R`, `test-controls.R`, `test-coverage.R` and
  `test-minimize.R` are E2’s. Their oracle is zufuzz’s run-once over the
  same inputs, through the fixtures’ `ZUFLF_TEST_ENGINE` (`"none"` for
  run-once, `"auto"` for an AFL++ worker), in libFuzzer’s
  individual-files mode (`input_files()`), which runs exactly the inputs
  given, in order. The AFL++ half of the cross-engine test needs
  `afl-tmin`: it runs on `R-CMD-check.yaml`’s `afl-engine` job and skips
  elsewhere.
- **An installed copy is current only if its R functions are the
  namespace’s**, names, formals and bodies
  (`installed_companion_lib()`); with `ZUFLF_TEST_INSTALL=true` the
  helper always builds from the source tree. Names alone let
  gctorture.yml’s cached library run E1’s bridge under E2’s tests.
- `test-bridge.R`, `test-signals.R`, `test-reexec.R` and
  `test-wrapper.R` are E1’s; the first three skip under
  `devtools::test()` unless the installed copy is current (see
  Commands).
- `test-gate-a.R` is Gate A’s: every E1-E2 fixture run again and reduced
  to an outcome (status, artifacts, sidecars, the lines libFuzzer and
  zufuzz print), compared with `plain_linux`, the table in that file,
  which every plain Linux leg checks. On Linux it runs each case a
  second time with the compiler’s ASan runtime in `LD_PRELOAD`
  (`asan_preload()`, `detect_leaks=0`), except in an R that already has
  a sanitizer runtime; `ZUFLF_GATE_A_PRELOAD=required` (set by
  `tools/ci/platform.sh` on Ubuntu) makes a missing runtime an error
  rather than a skip. It skips under gctorture, which it would not
  exercise. A new E-stage fixture gets a case and a row there.
- `test-preload.R` is E3’s: the preload’s symbols and dependencies by
  `nm` and `objdump`/`otool`, then Configuration B on Linux with a
  target built from `fixtures/native-asan.c` by clang
  `-fsanitize=address,fuzzer-no-link` (`config_b()` in
  `helper-harness.R`), judged by libFuzzer’s own “Loaded” line against
  the harness’s R sites, and the overflow’s `SUMMARY:` line on replay.
  `ZUFLF_PRELOAD_TEST=required` (set by `tools/ci/platform.sh` on
  Ubuntu, which installs clang and its runtime) makes a missing piece an
  error; elsewhere it skips. On macOS it records what
  `DYLD_INSERT_LIBRARIES` does, with SIP’s state (stripped when SIP is
  on; with SIP off on arm64, fatal to the arm64e `/bin/sh`). E4 adds the
  check’s process decision in R (`-workers` alone and `-fork` with input
  files run inputs, \#23) and, on the sanitizer jobs, the reason it
  gives checked against `nm` on R’s executable, then `LD_PRELOAD`, then
  what the executable needs (#25, \#28: the r-hub gcc-asan image
  preloads libasan from its `R` and `Rscript` scripts).
- `test-build.R` is E0’s: `nm` on the loaded shared object (defined
  `LLVMFuzzerRunDriver` and `__sanitizer_cov_8bit_counters_init`, no
  `main`), the driver’s `-help=1` output against the vendored
  `FuzzerFlags.def` and the `argv[0]` passed, zufuzz’s region size
  through `R_GetCCallable()` against zufuzz’s own `counter_size()`, and
  global symbol resolution. It sets zufuzz’s region with
  `zufuzz:::counter_alloc()` and restores it.
- `helper-nm.R` reads `nm -D` (Linux) or `nm -g` (macOS) in POSIX
  format; `test-helper-nm.R` keeps it from passing vacuously.
- The suite takes about three minutes (Gate A’s doubles the campaigns,
  and triples them on Linux), nearly all of it the campaigns (the
  `-fork` run about 15 seconds); `R CMD check` adds about a minute, most
  of it compiling libFuzzer.

## Continuous integration

The shared workflows this package calls:

- `R-CMD-check.yaml`: `r-cmd-check.yml`, with the Windows rows dropped
  from `runners`, `nosuggests` and `nold` in the full profile, and
  `allowed-warnings` for `compiled code` and `compilation flags used`
  (see below). A second job, `afl-engine`, runs it on one Ubuntu leg
  with AFL++ from apt (`tools/ci/install-afl.sh`), in both profiles, for
  `test-gate.R`’s AFL++ half.
- `native-checks.yml`: `sanitizers.yml` (with `asan`, and
  `tools/ubsan.supp` for three null-pointer sites in the vendored
  libFuzzer), `valgrind.yml` (with `tools/valgrind.supp`: cli’s ticker
  thread and ps’s process scan under
  `processx::run(cleanup_tree = TRUE)`, nothing of this package’s),
  `lto.yml`, `rchk.yml` (zufuzz through `github-packages`, the vendored
  objects excluded), `analyzers.yml` (C only, so it analyses nothing;
  the analyzers check is `libfuzzer.yaml`’s clang analyzer),
  `cran-special.yml` and `vendor.yml` over `tools/vendor/verify`.
- `gctorture.yml`: the example caller, wide step on pull requests, step
  100 weekly, and a `step` input on dispatch (E1) for the step-20 run a
  `full` stage needs.
- `libfuzzer.yaml`, the package’s own: `tools/ci/libfuzzer-linux.sh` on
  Ubuntu (see Commands), gated through `changes.yml`; since E3 it also
  checks each build’s preload object and the `-Bsymbolic` link. Since E4
  it also runs `tools/ci/analyze.sh` (clang’s static analyzer, the
  analyzers check) and `tools/bridge/driver` under ASan and UBSan.
- `alloc-failure.yaml`: `alloc-failure.yml` over
  `tools/alloc-exercise.R`, weekly, on dispatch, and on a pull request
  that changes it; libstdc++ exempt (libFuzzer’s `operator new`).
- `mutation.yaml`: `mutation.yml` over `src/bridge_core.cpp` against
  `tools/bridge/driver`, on dispatch and on a pull request that changes
  the core or the driver; reported, never gated.
- `platforms.yaml`: `platforms.yml` on macOS and Ubuntu (no Windows),
  running `tools/ci/platform.sh`: Gate A’s outcome comparison and E3’s
  Configuration B (`tools/ci/gate-a-tests.R`, which fails on a skip the
  platform does not excuse), with the ASan preload and Configuration B
  required on Ubuntu (clang and its runtime installed there), and in the
  full profile `tools/gate-a/memory.R` over 10 000 escaped errors on
  Ubuntu, and on macOS 10 000 on a dispatch and 1 000 otherwise (design,
  2026-12-10). A dispatch needs the workflow on `main`.
- `assurance.yaml`: `assurance.yml` with `ungated-jobs: fail`, over
  [`.agents/assurance.md`](https://pedrobtz.github.io/zufuzz.libfuzzer/.agents/assurance.md).
- `coverage.yaml`: `coverage.yml` with `native: true`.
- `pkgdown.yaml`: the site.

The roadmap marks E0, E1, Gate A and the three closing stages `full`.

Deliberate deviations from the shared rules, because the package is
never submitted to CRAN and does not build on Windows:

- **No `cran-release.yaml`.** It tags a CRAN submission when
  `CRAN-SUBMISSION` is committed; there is never one here. A release is
  a `0.1.0` tag and a GitHub release, which r-universe builds (roadmap
  E6).
- **No Windows R-devel runner row** in `R-CMD-check.yaml`, which
  `pkg-implement` adds to stand in for CRAN’s Windows check. The package
  is `OS_type: unix` and libFuzzer’s Windows sources are MSVC-only; E0
  drops the default Windows legs from `runners` instead.
- **No CRAN-submission issue, no `cran-comments.md`, no
  `pkg-cran-review`.** The Review stage is `pkg-critical-review` alone.
- **The compiled-code check about `abort`, `exit` and stderr is
  expected**: that is the package’s purpose (design §13). R 4.6 under
  `--as-cran` reports it as a WARNING, not the NOTE the design expected
  (2026-12-09), so `R-CMD-check.yaml` lists `compiled code` in
  `allowed-warnings`, with `compilation flags used` for the per-object
  `-Wno-*` flags above, and so do the `sanitizers`, `valgrind`, `lto`
  and `cran-special` calls in `native-checks.yml` (the input since
  r-actions v1.56.0). Every other warning still fails.

## Vendored native code

libFuzzer, from LLVM’s compiler-rt (Apache-2.0 WITH LLVM-exception),
release `llvmorg-18.1.8`, commit
`3b5b5c1ec4a3095ab096dd780e84d7ab81f3d7ff`, taken from the release asset
`compiler-rt-18.1.8.src.tar.xz` (SHA-256 `e054e99a…f892f`).
[`src/libfuzzer/VERSION`](https://pedrobtz.github.io/zufuzz.libfuzzer/src/libfuzzer/VERSION)
has the full record,
[`tools/vendor/checksums.sha256`](https://pedrobtz.github.io/zufuzz.libfuzzer/tools/vendor/checksums.sha256)
a checksum per file, and
[`tools/vendor/subset.sh`](https://pedrobtz.github.io/zufuzz.libfuzzer/tools/vendor/subset.sh)
the one statement of the file subset: every `Fuzzer*.cpp`, `.h` and
`.def` of `lib/fuzzer/`, less the Windows and Fuchsia sources,
`FuzzerMain.cpp` and `FuzzerInterceptors.cpp`, plus compiler-rt’s
`LICENSE.TXT`. 18.1.8 because zufuzz’s `tools/fdp/` already diffs
against it, and because it has both behaviours zufuzz’s design §4 relies
on: `SetSigaction` chains an upstream `SA_SIGINFO` `SIGSEGV` handler,
and an uninstrumented run warns “no interesting inputs” and keeps going.
GCC 13 and Apple clang 17 build it.

To update: `tools/vendor/update <llvmorg-tag> <commit>` (the commit from
`gh api repos/llvm/llvm-project/git/refs/tags/<tag>`, dereferenced),
which replaces the tree, writes `VERSION` and the checksums, and runs
`tools/vendor/verify`; then rerun `tools/ci/libfuzzer-linux.sh`, since a
new release may bring new compiler noise. `vendor.yml` fails a pull
request that changes `src/libfuzzer/` without `VERSION` and the
checksums. `LICENSE.note` and
[`inst/COPYRIGHTS`](https://pedrobtz.github.io/zufuzz.libfuzzer/inst/COPYRIGHTS)
record the licence; `Authors@R` has the LLVM Project as `cph`.

Two deviations from the shared `native-code.md` rules, both fixed by the
design: the tree lives in `src/libfuzzer/` (pinned version in
`src/libfuzzer/VERSION`), not `src/vendor/`; and it is never patched, so
`abort`, `exit` and stderr writes in it stay, where a CRAN package would
patch them out. There are no local patches.
