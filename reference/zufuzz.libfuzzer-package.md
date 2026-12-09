# zufuzz.libfuzzer: In-Process 'libFuzzer' Engine for 'zufuzz'

The in-process fuzzing engine for the 'zufuzz' package, on Linux and
macOS. It vendors 'libFuzzer' from a pinned 'LLVM' release and drives it
through 'LLVMFuzzerRunDriver', registering the coverage counters that
'zufuzz' instruments R code into. A bridge resets R's signal handlers,
runs each input under unwind protection, and turns an escaped R error
into a crash artifact with a JSON sidecar, gated by an expected
fingerprint while minimizing. A re-exec wrapper supports '-fork',
'-jobs' and '-minimize_crash', and preload_path() gives the object to
preload for sanitized targets. Distributed through r-universe, never
'CRAN'.

## See also

Useful links:

- <https://github.com/pedrobtz/zufuzz.libfuzzer>

- <https://pedrobtz.github.io/zufuzz.libfuzzer/>

- Report bugs at <https://github.com/pedrobtz/zufuzz.libfuzzer/issues>

## Author

**Maintainer**: Pedro Baltazar <pedrobtz@gmail.com> \[copyright holder\]

Authors:

- Pedro Baltazar <pedrobtz@gmail.com> \[copyright holder\]

Other contributors:

- LLVM Project (libFuzzer, vendored in src/libfuzzer/; see
  inst/COPYRIGHTS) \[copyright holder\]
