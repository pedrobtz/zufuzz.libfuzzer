# Changelog

## zufuzz.libfuzzer 0.0.0.9000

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
