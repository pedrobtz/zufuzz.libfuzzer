# Fixture: an instrumented target, so zufuzz has a counter region for the
# bridge to register. Says how many sites it has before the campaign.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

classify <- function(data) {
  if (length(data) >= 1L && data[[1L]] == as.raw(0x7a)) {
    if (length(data) >= 2L && data[[2L]] == as.raw(0x66)) {
      return("both")
    }
    return("first")
  }
  "neither"
}
instrument("classify")
message("zufuzz fixture: sites ", instrumentation_report()$n_sites)

fuzz(function(data) classify(data), engine = "libfuzzer")
