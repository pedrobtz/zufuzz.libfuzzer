# zufuzz.libfuzzer: design

This package has no design document of its own. Its design is part of
zufuzz's, [`zufuzz/.agents/design.md`][design], which is the single source
of truth; this file only points into it. A decision about the companion is
made, and recorded, there. There is no RFC for either package in
`pedrobtz/packages`.

## What it is

zufuzz.libfuzzer is the in-process engine of zufuzz, for Linux and macOS.
zufuzz, the CRAN package, instruments R code into a counter region, provides
the data provider, replay, minimization and the launcher, and contains no
engine. This companion carries everything a CRAN package may not: libFuzzer
vendored from a pinned LLVM release, `bridge.cpp` calling
`LLVMFuzzerRunDriver`, the signal reset, unwind protection around the R
callback, `abort()` on an escaped R error behind the expected-fingerprint
gate, the re-exec wrapper for `-fork`, `-jobs` and `-minimize_crash`, and
`preload_path()`. Its only R-level export is `preload_path()`; a user runs it
through zufuzz, as `fuzz(engine = "libfuzzer")` or `fuzz_file()`.

## Where the design lives

| Topic | Section of zufuzz's design |
| --- | --- |
| Why there are two packages; the architecture diagram | [§0 Goal and the model we are copying][s0] |
| The packaging decisions and their evidence | [§1 Second to third revision (the packaging)][s1] |
| What the companion's 0.1.0 includes | [§2 Product boundary: 0.1.0 includes][s2], the `zufuzz.libfuzzer (r-universe)` list |
| The bridge: driver, callback, escaped error | [§4 In-process (the zufuzz.libfuzzer companion, Linux and macOS)][s4] |
| Signals, R's handlers and `R_NO_SEGV_HANDLER` | [§4 Signals: the R-specific trap][s4sig] |
| `-timeout`, `-rss_limit_mb`, `-fork`/`-jobs` and the re-exec wrapper | [§4 Timeouts, memory, interrupts][s4time] |
| `rng_seed`, `gc_torture` | [§4 R-level determinism aids][s4det] |
| The unguided baseline | [§4 Unguided baseline][s4base] |
| The counter region, its `libfuzzer` sink and its registration | [§6 Coverage representation][s6] |
| Artifact layout, sidecars, the re-exec wrapper's path | [§8 Corpus, artifacts, metadata][s8] |
| Fingerprints and minimization | [§9 Reproduction, findings, minimization][s9] |
| Configurations A and B, the preload object | [§10 Two ways to get a sanitized R process][s10cfg] and [§10 The symbol-resolution trap][s10trap] |
| Native findings, platforms | [§10 Artifacts, replay, and fingerprints for native findings][s10art], [§10 Platforms and the Docker image][s10plat] |
| Packaging rules for the companion | [§13 Packaging constraints][s13], the `zufuzz.libfuzzer` list |
| Layers, files and their responsibilities | [§15 Architecture and implementation map][s15], [§15 File responsibilities][s15files] |
| What must still be verified empirically | [§16 Open items][s16], items 1–3 and 5–8 |

## Decisions already fixed for this package

Each is decided in zufuzz's design (§1, §2, §13) and is listed here only so
that this repository's files can be checked against it:

- **r-universe only, never CRAN.** The compiled code calls `abort()` and
  writes to stderr by purpose; `R CMD check`'s NOTEs about it are expected
  and not a defect. zufuzz reaches it through `Suggests` and
  `Additional_repositories: https://pedrobtz.r-universe.dev`.
- **libFuzzer is vendored verbatim** from a pinned LLVM release into
  `src/libfuzzer/`, as a file subset (no Windows or Fuchsia sources, no
  `FuzzerMain.cpp` or `FuzzerInterceptors.cpp`; `FuzzerBuiltinsMsvc.h` kept),
  with the version in `src/libfuzzer/VERSION`. It is never patched: every
  workaround goes in the bridge, which uses libFuzzer's documented interface
  only. `ZUFUZZ_LIBFUZZER_LIB` or `ZUFUZZ_CLANG` links an external archive
  instead.
- **`Depends: zufuzz`**, for the counter region (through `R_GetCCallable()`)
  and everything R-side. Dependencies point downward only.
- **C++17**, needing no LLVM at install time.
- **`OS_type: unix`**: Linux and macOS only; `Makevars.win` refuses to build
  with a clear message, because libFuzzer's Windows sources are MSVC-only.
- **The shared object loads with `local = FALSE`**, so a target package
  loaded later can resolve the sancov callbacks from it (§10).

## Decisions taken in this repository

Implementation choices a stage made within the design above, to be carried
into zufuzz's design when it next changes:

- **The pin is LLVM 18.1.8** (`llvmorg-18.1.8`, commit `3b5b5c1`), decided
  at E0 (2026-12-09): the release zufuzz's `tools/fdp/` already diffs
  against, with `SetSigaction`'s `SIGSEGV` chaining and the unguided
  baseline's keep-going behaviour (§4), and built clean by GCC 13 and Apple
  clang 17 once three GCC warnings are silenced per object, outside the
  tree (§16 items 2 and 8). `CLAUDE.md`, "Vendored native code", has the
  record.
- **`ZUFUZZ_CLANG` looks for `libclang_rt.fuzzer.a`,
  `libclang_rt.fuzzer-<arch>.a` and `libclang_rt.fuzzer_osx.a`**, through
  `--print-file-name` and then `--print-runtime-dir` (E0, 2026-12-09): the
  names the per-target and the older runtime layouts and Darwin give it.
  The archive's `FuzzerMain.o` is never linked, since nothing in a shared
  object references `main`.

- **zufuzz hands the campaign over through `libfuzzer_engine(run_input,
  args, harness, wrapper)`** (E1, 2026-12-09), an internal function zufuzz
  finds by name in this namespace: zufuzz keeps the target call,
  fingerprint gate, diagnostic and sidecar (`run_input()` returns `TRUE`
  once it has reported a finding) and builds the argument vector; this
  package writes the wrapper and runs the driver. One copy of the sidecar
  code, and no zufuzz internals here. Recorded in zufuzz's design §4 by
  pedrobtz/zufuzz#104, which adds the dispatch.
- **The callback nests `R_tryCatchError()` inside `R_UnwindProtect()`**
  (E1, 2026-12-09; §16 item 3): the handler catches an error that escapes
  `run_input()` (from `before_each`, say) before it reaches R's top level,
  where a non-interactive R would `exit()`; the clean-up catches any other
  jump (a restart, an interrupt) and aborts, since continuing the unwind
  would cross libFuzzer's frames. Both end as `crash-<sha1>`.
- **libFuzzer 18 does not handle a SIGSEGV that R has a handler for**
  (E1, 2026-12-09): `SegvHandler` calls the upstream `SA_SIGINFO` handler
  *instead of* its own (`return upstream_segv_handler(...)`), so the reset
  is what saves the artifact, for SIGSEGV as for the other five; §4's
  "libFuzzer first, R second" is corrected in pedrobtz/zufuzz#104. Seen by
  disabling the reset: every "with R's handler" crash in `test-signals.R`
  left no artifact.
- **`quit()` in a target is a `crash-` artifact** (E1, 2026-12-09, the
  roadmap's "what it does is recorded"): R's exit path runs and calls
  `exit()`, and libFuzzer's `atexit` handler, seeing the callback still
  running, reports "fuzz target exited", saves the input and exits 77. No
  sidecar: zufuzz saw no R error.
- **The wrapper names Rscript by absolute path** (E1, 2026-12-09), the
  `R.home("bin")` of the R that wrote it, rather than §4's
  `"$R_HOME/bin/Rscript"`: a re-executed child may not have `R_HOME`, and
  must run the same R. It is written beside itself and renamed into place.
- **libFuzzer re-executes without quoting** (E1, 2026-12-09):
  `Command::toString()` joins argv with spaces, so a working directory,
  corpus path or flag value containing whitespace breaks `-fork`, `-jobs`
  and `-minimize_crash`. Upstream's behaviour, documented rather than
  worked around; the wrapper's own contents are quoted.
- **Under `-fork`, every job gets the user's `-seed`** (E1, 2026-12-09):
  libFuzzer passes the flag through, so with `-seed` and an uninstrumented
  target every job repeats the same input. `test-reexec.R` runs `-fork`
  without `-seed`, with a dictionary that makes a crash likely within a
  few dozen runs, and asserts at least three distinct crashes out of the
  dozens it reaches.
- **Under `-fork`, the exit status is the last job's** (E1, 2026-12-09):
  libFuzzer exits with the code of the last child it ran, 0 or 77 by
  which job happened to be last, and on macOS with the raw `system()`
  status (77 << 8), which `exit()` truncates to 0. Seen in CI, where the
  same run exited 77 on Ubuntu and 0 on macOS. A forked campaign's outcome
  is read from its artifacts, as zufuzz's launcher reads every engine's
  (§12); `test-reexec.R` checks the status against libFuzzer's own
  "INFO: exiting:" line.
- **Counters are registered with the package's own sancov calls**
  (E1, 2026-12-09): under ASan, R's executable (clang) or `libasan` (GCC)
  defines `__sanitizer_cov_8bit_counters_init` and
  `__sanitizer_cov_pcs_init` as weak no-ops, which a plain call from the
  bridge binds to, so libFuzzer saw no module. The bridge looks both up
  with `dlsym()` on its own shared object, which finds the vendored (or
  linked external) libFuzzer's definitions first. Seen on PR #16's ASan
  legs.
- **The vendored libFuzzer's own UB is suppressed, not patched** (E1,
  2026-12-09): three null-pointer sites with a length of zero
  (`FuzzerDictionary.h`, `FuzzerIO.cpp`, `FuzzerTracePC.h`) are listed in
  `tools/ubsan.supp` for the sanitizer jobs; `src/libfuzzer/` stays
  byte-for-byte upstream, which compiler-rt itself never builds with a
  sanitizer.

- **Gate A's oracle is plain Linux's outcome of each E1–E2 fixture**
  (Gate A, 2026-12-10): `test-gate-a.R` reduces every fixture's campaign
  to its exit status, artifacts, sidecars and the lines libFuzzer and
  zufuzz print, and holds the plain-Linux table there; every plain Linux
  leg checks it, and macOS and Linux with ASan in `LD_PRELOAD` must equal
  it. The one difference libFuzzer makes on purpose, `-fork`'s exit
  status, enters as "the status libFuzzer's `INFO: exiting:` line names".
- **The ASan-preloaded configuration runs with `detect_leaks=0`**
  (Gate A, 2026-12-10): R does not free everything at exit, and
  LeakSanitizer's report would replace every campaign's exit status, the
  outcome under comparison; leaks are the memory script's question. ASan
  is not preloaded into an R that already has a sanitizer runtime (the
  sanitizer jobs), which would be a second runtime.
- **Gate A's leak test runs 10 000 escaped errors in every full profile
  on Ubuntu and on a dispatch on macOS, and 1 000 on macOS's other full
  runs** (2026-12-10): a 100-minute job on one of about five shared macOS
  runners every week costs more than the tenfold sensitivity it buys over
  the shared code Ubuntu already covers; the rule per error is the same
  at every N. It measures the fork parent, the R process that lives
  through every error, by VmRSS on Linux and by physical footprint on
  macOS, whose RSS falls as the system compresses an idle process's pages.

- **The companion passes `-detect_leaks=0` first** (Gate A, 2026-12-10,
  #20): under any sanitizer runtime libFuzzer re-runs every input on which
  R allocates more than it frees (nearly all of them) until it gives up
  after 1000 attempts, which breaks per-input controls and `coverage_out`
  against run-once; under zufuzz's `ASAN_OPTIONS=detect_leaks=0` that
  re-run detects nothing, and a `leak-` artifact is not a zufuzz finding.
  `driver_argv()` puts it right after argv[0], so a user's later
  `-detect_leaks=1` still wins. To be carried into zufuzz's §4 and §10.

- **The preload is libFuzzer and a small R-free glue, linked to no
  sanitizer, preloaded ahead of the target compiler's ASan runtime with
  `verify_asan_link_order=0`** (E3, 2026-12-10): one object then serves
  GCC's and clang's runtimes, where an Atheris-style merge of clang's static
  archive would tie the install to one clang and serve no GCC target; the
  check is safe to turn off because the preload defines nothing ASan
  intercepts (`test-preload.R`). Measured in an Ubuntu 24.04 container
  (stock R, clang 18): the runtime first keeps the trap (one module, R's),
  the preload first without the option makes ASan die at startup. Recorded
  in zufuzz's design §10 by pedrobtz/zufuzz#108.
- **The package's object is linked `-Bsymbolic` on Linux, and the bridge
  drives the libFuzzer the global scope resolves** (E3, 2026-12-10):
  without it the package's copy of libFuzzer and the preload's built and
  destroyed one set of globals twice (an ASan double free at exit), and a
  target registered with the preload's copy while the package's ran. The
  bridge takes `LLVMFuzzerRunDriver` from the main program's handle and
  the driver and both registration calls from that object's own handle
  (the Gate A rule, generalised); not through `RTLD_DEFAULT`, which glibc
  resolves in the caller's scope, the object itself first under
  `-Bsymbolic`, so it always answered with the package's own copy.
- **The startup check reads libFuzzer's line through a pipe on fd 2**
  (E3, 2026-12-10): only the process can read its own line, and the
  bridge uses libFuzzer's documented interface only. On when a sanitizer
  runtime is in the process or a preload drives; off in a process that
  runs no input and under a `-close_fd_mask` with bit 2. Which processes
  run inputs is libFuzzer's driver's decision, made from flags parsed as
  its `ParseFlags()` parses them (corrected in E4, 2026-12-10, #23: E3 read
  any `-fork`, `-jobs`, `-workers`, `-merge`, `-set_cover_merge`,
  `-minimize_crash` or `-cleanse_crash` above 0 as a parent, but
  `-workers` alone, `-jobs` with no worker left, and input files under
  `-fork` or `-merge` all run inputs in the process itself). The reader copies every byte to stderr at
  once; fd 2 is put back at the first input (or at exit) and the reader
  joined, so nothing is reordered. A libFuzzer `_Exit()` before the first
  input (only its "PC tables" size error) can lose what the reader had not
  copied.
- **`preload_path()` takes no argument** (E3, 2026-12-10), as
  `atheris.path()` and Ruzzy's `ASAN_PATH`: the right runtime is the target
  compiler's, which R cannot know. `src/install.libs.R` installs the
  object under `preload/`; a missing one is `zufuzz_libfuzzer_no_preload`.
- **Configuration A on a clang-built R cannot get native counters**
  (E3, 2026-12-10): the static runtime in R's executable comes before any
  preload, so the check names the executable instead. zufuzz's §10 said
  the preload "works there too"; corrected there by pedrobtz/zufuzz#108,
  with Stage 10's image as the evidence still to come.
- **On macOS, `DYLD_INSERT_LIBRARIES` does not reach R through Rscript,**
  which starts R through `/bin/sh` (2026-12-10, recorded, not worked
  around). With SIP enabled (a maintainer's macOS 15) SIP removes the
  variable there and the campaign runs without the preload. With SIP
  disabled (GitHub's arm64 runner) dyld inserts the object into `/bin/sh`
  too, an arm64e binary that cannot load an arm64 library, and ends the
  shell ("incompatible architecture ... need 'arm64e'", status 2), so
  nothing runs. `test-preload.R` logs the outcome and SIP's state on each
  macOS leg and asserts the case it finds. macOS builds the object
  (`-dynamiclib`); Configuration B is Linux's.
- **The bridge's R-free core is its own translation unit**
  (E4, 2026-12-10): `src/bridge_core.cpp` holds the coverage sums, the
  Loaded-line parser, the which-process-runs-inputs model and the tee's
  copy loop, with no R header, so that `tools/bridge/driver` tests them
  outside R and r-actions' `mutation.yml` mutates them. Mull needs an
  executable to kill a mutant, and the R suite, which loads the bridge
  into R, cannot be one; the rest of `bridge.cpp` calls R or ends the
  process, and the R suite stays its test.
- **The driver's oracle is libFuzzer itself** (E4, 2026-12-10): it
  includes the vendored `FuzzerDriver.cpp` for its `ParseFlags()` and
  calls `TracePC::PrintModuleInfo()` for the Loaded line, so the model is
  compared with the code it models rather than with a second reading of
  it. It is a test tool only; the bridge still uses libFuzzer's
  documented interface alone.
- **The analyzers check is clang's static analyzer** (E4, 2026-12-10,
  #12): r-actions' `analyzers.yml` passes GCC's `-fanalyzer` through
  `CFLAGS`, which no C++ compile reads, and `src/` is C++.
  `tools/ci/analyze.sh` runs `clang --analyze` over the package's own
  three sources, every finding an error, and a canary leak it must report;
  `libfuzzer.yaml` runs it on every pull request. A leak on a path that
  ends in `Rf_error()` is out of its reach (the call is `noreturn`), so
  `zflf_run_driver()` frees before it raises by construction and
  `alloc-failure.yaml` exercises those paths.
- **`zflf_run_driver()` allocates before it registers anything** (E4,
  2026-12-10, #13): what can raise an R error first, then argv, the PC
  table and the coverage sums, all freed if one fails, and only then the
  registration with libFuzzer, so a failed allocation leaves no
  half-registered region and a second call starts over.
- **alloc-failure exempts libstdc++** (E4, 2026-12-10): libFuzzer
  allocates with `operator new`, which throws `std::bad_alloc` through its
  frames to `std::terminate()`; `src/libfuzzer/` is never patched, so
  those positions are findings nobody can fix. The bridge allocates with
  `calloc()` and `strdup()`, never `new`, so all of it is swept.
- **The tee's fault paths are tested with read() and write() scripted**
  (E4, 2026-12-10, #27): mutation's first run left four non-equivalent
  survivors in `zflf_tee_copy()`'s EINTR and short-write handling, which
  files and pipes never reach on demand (a Linux pipe never splits a
  4096-byte write). `tools/bridge/driver` defines `read()` and `write()`
  itself and scripts EINTR, a zero return and short writes on the copy's
  two descriptors, the other calls passing to the C library; signals and
  timers would kill the same mutants only by timing. Fixed in E4 before
  merging rather than deferred, so the stage closes with no live
  survivor; the five that survive the next run are equivalent.

[design]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md
[s0]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#0-goal-and-the-model-we-are-copying
[s1]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#second--third-revision-the-packaging
[s2]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#010-includes
[s4]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#in-process-the-zufuzzlibfuzzer-companion-linux-and-macos
[s4sig]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#signals-the-r-specific-trap
[s4time]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#timeouts-memory-interrupts
[s4det]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#r-level-determinism-aids
[s4base]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#unguided-baseline
[s6]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#6-coverage-representation
[s8]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#8-corpus-artifacts-metadata
[s9]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#9-reproduction-findings-minimization
[s10cfg]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#two-ways-to-get-a-sanitized-r-process-linux-first
[s10trap]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#the-symbol-resolution-trap-why-atheris-ships-asan_with_fuzzerso
[s10art]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#artifacts-replay-and-fingerprints-for-native-findings
[s10plat]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#platforms-and-the-docker-image
[s13]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#13-packaging-constraints
[s15]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#15-architecture-and-implementation-map
[s15files]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#file-responsibilities
[s16]: https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md#16-open-items-to-verify-empirically-not-assumptions
