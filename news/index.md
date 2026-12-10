# Changelog

## zufuzz.libfuzzer 0.0.0.9000

- Comparison forwarding (zufuzz’s Stage 9, pedrobtz/zufuzz#26). The
  bridge installs a hook through zufuzz’s `zufuzz_set_cmp_hook()`, and
  turns the hints of zufuzz’s comparison sites into libFuzzer’s
  `__sanitizer_weak_hook_memcmp`, `__sanitizer_weak_hook_memmem` and
  `__sanitizer_cov_trace_cmp8`, with a synthetic `pc` per site. A string
  compared with `==`, looked up with `%in%` or
  [`switch()`](https://rdrr.io/r/base/switch.html), or searched for with
  a fixed [`grepl()`](https://rdrr.io/r/base/grep.html) is solved in a
  few thousand executions. It needs zufuzz 0.0.0.9001.

- The startup check now runs in exactly the processes where libFuzzer’s
  driver runs inputs. It reads the flags the way libFuzzer’s own
  `ParseFlags()` does
  ([\#23](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/23)). It
  used to stay off under `-workers` without `-jobs`, and when `-fork` or
  `-merge` was given input files, which libFuzzer runs in the process
  itself.

- When `fuzz(engine = "libfuzzer")` cannot allocate the driver’s
  arguments, PC table or coverage sums, the bridge now frees what it had
  already allocated and raises an R error. Nothing is registered with
  libFuzzer first, so a second call can start over
  ([\#13](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/13)).

- [`preload_path()`](https://pedrobtz.github.io/zufuzz.libfuzzer/reference/preload_path.md),
  the package’s one export, returns the preload object for a target
  package built with AddressSanitizer on a stock R (zufuzz’s
  Configuration B, Stage E3,
  [\#6](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/6)):
  libFuzzer and a small glue, nothing of R’s. Preloaded ahead of the
  ASan runtime (`LD_PRELOAD=<preload_path()>:<runtime>`, with
  `ASAN_OPTIONS=...:verify_asan_link_order=0`), its sancov callbacks
  come before the runtime’s, so a target built with
  `-fsanitize=address,fuzzer-no-link` registers its counters with
  libFuzzer and its heap overflows become `crash-` artifacts. When the
  preload is loaded, the bridge drives it rather than its own copy.

- Under a sanitizer runtime or a preload, the bridge reads libFuzzer’s
  `INFO: Loaded N modules (M inline 8-bit counters)` line at the first
  input, reports how many native counters arrived, and warns when none
  did, saying where the target’s callbacks went instead. On Linux the
  package’s shared object is linked `-Bsymbolic`, so its own copy of
  libFuzzer and a preloaded one keep their globals apart.

- The bridge behaves the same on macOS (Apple clang) and on Linux with
  an ASan runtime in `LD_PRELOAD` as on plain Linux, fixture for
  fixture, and a `-fork` campaign’s parent holds its memory over 10 000
  escaped R errors (Gate A,
  [\#5](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/5)).

- Under a sanitizer runtime (an ASan-built R, or ASan preloaded) each
  input now runs once, as under run-once, so `before_each`, `rng_seed`,
  `gc_torture` and `coverage_out` agree with it: the companion passes
  libFuzzer `-detect_leaks=0` before every other flag, since libFuzzer
  otherwise re-ran nearly every R input to look for leaks
  ([\#20](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/20)). A
  harness’s own `-detect_leaks=1` still turns it back on.

- Findings carry the same fingerprints as under zufuzz’s other engines,
  and the per-input controls work in-process (Stage E2,
  [\#4](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/4)): with
  `ZUFUZZ_EXPECT_FINGERPRINT` set, an R error with another fingerprint
  returns to libFuzzer instead of aborting, which is what lets zufuzz’s
  `minimize()` run libFuzzer’s `-minimize_crash` without switching bugs;
  `before_each`, `rng_seed` and `gc_torture` act on each input as under
  run-once.

- `fuzz(engine = "libfuzzer", coverage_out =)` writes zufuzz’s coverage
  report during the campaign: the bridge sums the counters across inputs
  and rewrites the report whenever the sums change, so it is current
  however the campaign ends, a timeout or a finding included.

- A harness that calls `fuzz(engine = "libfuzzer")` and is run as
  `Rscript harness.R corpus/` is a libFuzzer campaign in that process
  (Stage E1,
  [\#3](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/3)). The
  bridge registers zufuzz’s counter region with libFuzzer, resets R’s
  handlers for SIGSEGV, SIGILL, SIGBUS, SIGINT, SIGUSR1 and SIGUSR2 so
  that libFuzzer’s own are installed, and runs each input under unwind
  protection. An escaped R error writes zufuzz’s diagnostic and sidecar
  and then aborts, so libFuzzer saves the input as `crash-<sha1>` and
  exits 77; native crashes are `crash-` artifacts, hangs past `-timeout`
  are `timeout-` artifacts (exit 70), and Ctrl-C stops the campaign
  (exit 72). With nothing instrumented the campaign is the unguided
  baseline and libFuzzer says so.

- `-fork`, `-jobs` and `-minimize_crash` work: libFuzzer re-executes a
  wrapper script, `.zufuzz/bin/<sha1>.sh`, which runs the harness with
  `R_NO_SEGV_HANDLER=1`.

- libFuzzer is vendored from LLVM 18.1.8 (`llvmorg-18.1.8`) into
  `src/libfuzzer/`, verbatim, as the file subset zufuzz’s design names,
  and linked into the package’s shared object, which builds with GCC and
  clang as C++17. `tools/vendor/verify` re-downloads the release and
  compares (Stage E0,
  [\#2](https://github.com/pedrobtz/zufuzz.libfuzzer/issues/2)).

- `ZUFUZZ_LIBFUZZER_LIB=<archive>` or `ZUFUZZ_CLANG=<clang>` at install
  time link an external libFuzzer archive instead of the vendored one.

- The package depends on zufuzz, and loads its shared object with
  `local = FALSE`, so a target package loaded later resolves libFuzzer’s
  sancov callbacks from it. It is `OS_type: unix`: Linux and macOS only.
