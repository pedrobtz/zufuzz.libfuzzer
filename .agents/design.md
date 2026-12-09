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
