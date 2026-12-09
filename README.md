
# zufuzz.libfuzzer

<!-- badges: start -->
[![R-CMD-check](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/workflows/R-CMD-check.yaml/badge.svg)](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/workflows/R-CMD-check.yaml)
[![coverage](https://raw.githubusercontent.com/pedrobtz/zufuzz.libfuzzer/gh-pages/badges/coverage.svg)](https://github.com/pedrobtz/zufuzz.libfuzzer/actions/workflows/coverage.yaml)
<!-- badges: end -->

zufuzz.libfuzzer is the in-process libFuzzer engine for
[zufuzz](https://github.com/pedrobtz/zufuzz), on Linux and macOS. zufuzz
instruments R code and runs harnesses; this companion links a vendored
libFuzzer and drives it, so a harness run as
`Rscript harness.R corpus/ -max_len=...` is a libFuzzer campaign. It is
distributed through r-universe and is never submitted to CRAN, because its
compiled code calls `abort()` and writes to stderr by design.

It is under construction: it builds and links libFuzzer (LLVM 18.1.8,
vendored), and nothing runs a campaign yet. The plan is in
[its roadmap](https://github.com/pedrobtz/zufuzz.libfuzzer/blob/main/.agents/roadmap.md).

## Installation

You can install the development version of zufuzz.libfuzzer from
[GitHub](https://github.com/) with:

``` r
# install.packages("pak")
pak::pak("pedrobtz/zufuzz.libfuzzer")
```

It needs zufuzz, a C++17 compiler and Linux or macOS; no LLVM is needed.
To link another libFuzzer instead of the vendored one, set
`ZUFUZZ_CLANG=clang` (clang's own `libclang_rt.fuzzer` archive) or
`ZUFUZZ_LIBFUZZER_LIB=/path/to/libFuzzer.a` when installing.
