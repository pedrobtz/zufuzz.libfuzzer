# Fixture: Gate B's nested prefix (zufuzz roadmap). Four nested branches,
# one byte each, so coverage leads libFuzzer through "zufz" a byte at a
# time; unguided, the four bytes together are a 1 in 2^32 draw. Every
# comparison's operand is a call (data[[i]]), so no comparison hint helps:
# this is coverage guidance alone. ZUFUZZ_NO_INSTRUMENT=1 is the baseline.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

classify <- function(data) {
  if (length(data) >= 1L && data[[1L]] == as.raw(0x7a)) {
    if (length(data) >= 2L && data[[2L]] == as.raw(0x75)) {
      if (length(data) >= 3L && data[[3L]] == as.raw(0x66)) {
        if (length(data) >= 4L && data[[4L]] == as.raw(0x7a)) {
          stop("zufuzz fixture: reached the nested prefix")
        }
      }
    }
  }
  invisible(NULL)
}
instrument("classify")

fuzz(function(data) classify(data), engine = "libfuzzer")
