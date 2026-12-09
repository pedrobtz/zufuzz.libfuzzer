# Fixture: the per-input controls (zufuzz design §4, "R-level determinism
# aids"). For each input it appends one line to ZUFLF_TEST_LOG: the input,
# how many times before_each has run, the gctorture step the target runs
# under, and one random draw. The engine is ZUFLF_TEST_ENGINE ("libfuzzer"
# by default; "none" is the run-once oracle).
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

log <- Sys.getenv("ZUFLF_TEST_LOG")
count <- 0L

target <- function(data) {
  # gctorture2() returns the step it replaces; put it straight back.
  step <- gctorture2(0L)
  gctorture2(step)
  cat(
    sprintf(
      "%s before_each=%d torture=%d draw=%.17g\n",
      rawToChar(data),
      count,
      step,
      stats::runif(1L)
    ),
    file = log,
    append = TRUE
  )
  invisible(NULL)
}

fuzz(
  target,
  engine = Sys.getenv("ZUFLF_TEST_ENGINE", "libfuzzer"),
  before_each = function() count <<- count + 1L,
  rng_seed = 42L,
  gc_torture = 7L
)
