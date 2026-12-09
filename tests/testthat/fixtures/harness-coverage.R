# Fixture: an instrumented target for coverage_out, written to
# ZUFLF_TEST_COVERAGE. "zf" raises an R error and "zh" hangs; a two-byte
# input ending in "n" runs a loop as many times as its first byte, so its
# site's count is known; anything else returns. The engine is ZUFLF_TEST_ENGINE ("libfuzzer" by default;
# "none" is the run-once oracle).
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

classify <- function(data) {
  if (length(data) == 2L && data[[2L]] == as.raw(0x6e)) {
    for (i in seq_len(as.integer(data[[1L]]))) {
      if (i > 0L) NULL
    }
    return("loop")
  }
  if (length(data) >= 1L && data[[1L]] == as.raw(0x7a)) {
    if (length(data) >= 2L && data[[2L]] == as.raw(0x66)) {
      stop("zufuzz.libfuzzer fixture: zf")
    }
    if (length(data) >= 2L && data[[2L]] == as.raw(0x68)) {
      repeat {}
    }
    return("first")
  }
  "neither"
}
instrument("classify")

fuzz(
  function(data) classify(data),
  engine = Sys.getenv("ZUFLF_TEST_ENGINE", "libfuzzer"),
  coverage_out = Sys.getenv("ZUFLF_TEST_COVERAGE")
)
