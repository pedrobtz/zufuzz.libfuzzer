# Fixture: an instrumented R target in front of a sanitized native one
# (fixtures/native-asan.c, the library ZUFLF_TEST_ASAN_TARGET names), for
# the preload tests. Without ZUFLF_TEST_ASAN_TARGET it is the R target
# alone. Says how many R sites it has before the campaign.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

classify <- function(data) {
  if (length(data) >= 1L && data[[1L]] == as.raw(0x5a)) {
    if (length(data) >= 2L && data[[2L]] == as.raw(0x55)) {
      return("both")
    }
    return("first")
  }
  "neither"
}
instrument("classify")
message("zufuzz fixture: sites ", instrumentation_report()$n_sites)

so <- Sys.getenv("ZUFLF_TEST_ASAN_TARGET")
consume <- if (nzchar(so)) {
  # dyn.load()'s default, RTLD_LOCAL, as a package's own object is loaded.
  getNativeSymbolInfo("zflf_asan_consume", dyn.load(so))
}

fuzz(
  function(data) {
    classify(data)
    if (!is.null(consume)) .Call(consume, data)
  },
  engine = "libfuzzer"
)
