# Gate A's memory harness (tools/gate-a/memory.R): every input is an R
# error that escapes the target, so under -fork=1 -ignore_crashes=1 each
# job aborts on its first input and the parent starts the next one. N jobs
# are N consecutive escaped errors.
paths <- Sys.getenv("ZUFLF_GATE_A_LIBS")
if (nzchar(paths)) {
  .libPaths(c(
    strsplit(paths, .Platform$path.sep, fixed = TRUE)[[1L]],
    .libPaths()
  ))
}
suppressPackageStartupMessages(library(zufuzz))
fuzz(
  function(data) stop("zufuzz.libfuzzer Gate A: an escaped error"),
  engine = "libfuzzer"
)
