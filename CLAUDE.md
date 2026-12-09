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

Scaffolded 2026-12-09 with `create-pkg.sh`; no functionality yet. The
roadmap in
[`.agents/roadmap.md`](https://pedrobtz.github.io/zufuzz.libfuzzer/.agents/roadmap.md)
takes it to v0.1.0, starting with Stage E0 (vendoring libFuzzer). Until
E0, `DESCRIPTION` has no `Depends: zufuzz`, because zufuzz is not on
CRAN and the dependency would need `Remotes:`; E0 adds both.

## Versions and dependents

The current version’s parent issue is
[\#1](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/1) for
`v0.1.0`. Sibling packages that depend on this one: zufuzz, in
`Suggests` with
`Additional_repositories: https://pedrobtz.r-universe.dev` (design §13).
zufuzz’s Gate B (engine half), Stages 9, 10, 12, 17 and 20 wait on
stages here; zufuzz’s roadmap names which.

## Commands

Only the shared commands so far.

## Architecture

To be written as stages land; see zufuzz’s design §15 (“File
responsibilities”, the `zufuzz.libfuzzer` table). The scaffold set up C
through `usethis::use_c()`; E0 replaces it with C++17 (`bridge.cpp`)
over the vendored tree in `src/libfuzzer/`.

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

## Testing

None yet: no conformance suite, helpers or runtime to report.

## Continuous integration

The shared workflows this package calls:

- `R-CMD-check.yaml`: `r-cmd-check.yml`, quick on pull requests.
- `coverage.yaml`: `coverage.yml`.
- `pkgdown.yaml`: the site.

E0 adds `native-checks.yml`, `vendor.yml` and `assurance.yml` callers;
the roadmap marks E0, E1, Gate A and the three closing stages `full`.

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
- **cran-special’s compiled-code NOTEs about `abort`, `exit` and stderr
  are expected**: that is the package’s purpose (design §13).

## Vendored native code

libFuzzer, from LLVM (Apache-2.0 WITH LLVM-exception), vendored at E0.
The pinned release, the file subset, the checksums and the update
procedure are to be filled in then. Two deviations from the shared
`native-code.md` rules, both fixed by the design: the tree lives in
`src/libfuzzer/` (pinned version in `src/libfuzzer/VERSION`), not
`src/vendor/`; and it is never patched, so `abort`, `exit` and stderr
writes in it stay, where a CRAN package would patch them out. There are
no local patches.
