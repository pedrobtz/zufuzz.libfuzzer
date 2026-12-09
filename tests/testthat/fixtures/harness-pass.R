# Fixture: never errors, whatever it is given (zufuzz Stage 6's
# always-passes). With nothing instrumented, a campaign over it is the
# unguided baseline.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))
fuzz(function(data) invisible(length(data)), engine = "libfuzzer")
