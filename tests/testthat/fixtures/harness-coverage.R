# Fixture: an instrumented target for coverage_out, written to
# ZUFLF_TEST_COVERAGE. "zf" raises an R error and "zh" hangs; anything
# else returns. The engine is ZUFLF_TEST_ENGINE ("libfuzzer" by default;
# "none" is the run-once oracle).
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

classify <- function(data) {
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
