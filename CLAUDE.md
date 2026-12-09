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
export is to be `preload_path()`; users reach it through zufuzz’s
`fuzz(engine = "libfuzzer")` and `fuzz_file()`. It is distributed
through r-universe and never submitted to CRAN. It depends on zufuzz
(from E0) and on nothing else at run time.

The design is not in this repository. It is part of zufuzz’s
[`.agents/design.md`](https://github.com/pedrobtz/zufuzz/blob/main/.agents/design.md);
[`.agents/design.md`](https://pedrobtz.github.io/zufuzz.libfuzzer/.agents/design.md)
here is a pointer to the sections that apply, plus the decisions already
fixed for this package. A decision about the companion is made and
recorded in zufuzz’s design. It outranks this file: `CLAUDE.md` orients,
the design doc decides.

## Current state

Stage E0 of
[`.agents/roadmap.md`](https://pedrobtz.github.io/zufuzz.libfuzzer/.agents/roadmap.md)
is done (2026-12-09): libFuzzer vendored from LLVM 18.1.8, linked into
the shared object with GCC and clang, the `ZUFUZZ_LIBFUZZER_LIB` /
`ZUFUZZ_CLANG` override, and the CI. There is no user-facing function
yet; the bridge has only internal probes. Next is E1 (the driver,
artifacts, signals, unwind). `DESCRIPTION` has `Depends: zufuzz` with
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
  is the bridge: routine registration and, at E0, internal probes only
  (`zflf_driver_help`, which calls `LLVMFuzzerRunDriver` with `-help=1`,
  the one flag that returns; `zflf_help_flags`, the flag table compiled
  from the vendored `FuzzerFlags.def`; `zflf_region_size`, zufuzz’s
  region through `R_GetCCallable()`; `zflf_global_symbol`;
  `zflf_libfuzzer_source`). It declares libFuzzer’s interface itself
  rather than including its headers.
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
  upstream’s and harmless.
- **`NEWS.md`’s heading is `# zufuzz.libfuzzer 0.0.0.9000`**: R 4.6
  reads no entries under “(development version)” and `R CMD check` NOTEs
  it.

## Testing

- `test-build.R` is E0’s: `nm` on the loaded shared object (defined
  `LLVMFuzzerRunDriver` and `__sanitizer_cov_8bit_counters_init`, no
  `main`), the driver’s `-help=1` output against the vendored
  `FuzzerFlags.def` and the `argv[0]` passed, zufuzz’s region size
  through `R_GetCCallable()` against zufuzz’s own `counter_size()`, and
  global symbol resolution. It sets zufuzz’s region with
  `zufuzz:::counter_alloc()` and restores it.
- `helper-nm.R` reads `nm -D` (Linux) or `nm -g` (macOS) in POSIX
  format; `test-helper-nm.R` keeps it from passing vacuously.
- The suite runs in a few seconds; `R CMD check` takes about a minute,
  most of it compiling libFuzzer.

## Continuous integration

The shared workflows this package calls:

- `R-CMD-check.yaml`: `r-cmd-check.yml`, with the Windows rows dropped
  from `runners`, `nosuggests` and `nold` in the full profile, and
  `allowed-warnings` for `compiled code` and `compilation flags used`
  (see below).
- `native-checks.yml`: `sanitizers.yml` (with `asan`), `valgrind.yml`,
  `lto.yml`, `rchk.yml` (zufuzz through `github-packages`, the vendored
  objects excluded), `analyzers.yml` (C only, so it analyses nothing
  yet: \#12), `cran-special.yml` and `vendor.yml` over
  `tools/vendor/verify`.
- `gctorture.yml`: the example caller, wide step on pull requests, step
  100 daily.
- `libfuzzer.yaml`, the package’s own: `tools/ci/libfuzzer-linux.sh` on
  Ubuntu (see Commands), gated through `changes.yml`.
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
