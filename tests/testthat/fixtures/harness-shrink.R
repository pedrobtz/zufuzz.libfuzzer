# Fixture for minimize() under the companion: any input of 6 bytes or more
# is error "long", any of 2 to 5 bytes is a different error, "short", so
# shrinking a "long" finding below 6 bytes would switch bugs. Each target
# call appends "<pid> <step> <length>" to ZUFLF_TEST_LOG, <step> being 1 in
# a process libFuzzer started with -minimize_crash_internal_step=1: the
# record of what libFuzzer's minimizer ran.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

log <- Sys.getenv("ZUFLF_TEST_LOG")
step <- as.integer("-minimize_crash_internal_step=1" %in% commandArgs(TRUE))

target <- function(data) {
  if (nzchar(log)) {
    cat(Sys.getpid(), step, length(data), "\n", file = log, append = TRUE)
  }
  if (length(data) >= 6L) {
    stop("zufuzz.libfuzzer fixture: long")
  }
  if (length(data) >= 2L) {
    stop("zufuzz.libfuzzer fixture: short")
  }
  invisible(NULL)
}

fuzz(target, engine = "libfuzzer")
