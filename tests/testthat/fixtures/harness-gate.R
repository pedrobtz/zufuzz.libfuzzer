# Fixture: two different R errors, "za" and "zb", from two stop() calls,
# so their fingerprints differ (zufuzz design §9: the signalling call is
# part of it). Anything else passes. The engine is ZUFLF_TEST_ENGINE,
# "libfuzzer" by default: "none" makes the same file run-once, which is
# what replay() runs, and "auto" lets AFL++'s supervisor make it a worker.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

target <- function(data) {
  if (identical(data, charToRaw("za"))) {
    stop("zufuzz.libfuzzer fixture: error A")
  }
  if (identical(data, charToRaw("zb"))) {
    stop("zufuzz.libfuzzer fixture: error B")
  }
  invisible(NULL)
}

fuzz(target, engine = Sys.getenv("ZUFLF_TEST_ENGINE", "libfuzzer"))
