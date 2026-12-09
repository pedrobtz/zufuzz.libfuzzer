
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

It is under construction: nothing works yet. The plan is in
[its roadmap](https://github.com/pedrobtz/zufuzz.libfuzzer/blob/main/.agents/roadmap.md).

## Installation

You can install the development version of zufuzz.libfuzzer from
[GitHub](https://github.com/) with:

``` r
# install.packages("pak")
pak::pak("pedrobtz/zufuzz.libfuzzer")
```
