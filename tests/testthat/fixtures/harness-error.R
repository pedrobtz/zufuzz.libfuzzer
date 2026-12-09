# Fixture: an R error on any input beginning with "zf" (zufuzz Stage 6's).
# Deterministic, so its findings are known in advance: the seed "zf" gives
# crash-<sha1 of "zf">.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

target <- function(data) {
  if (length(data) >= 2L && identical(as.integer(data[1:2]), c(122L, 102L))) {
    stop("zufuzz.libfuzzer fixture: magic prefix reached")
  }
  invisible(NULL)
}

fuzz(target, engine = "libfuzzer")
