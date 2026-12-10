# Fixture: zufuzz#74. The target calls uninstrument() on its first input,
# while libFuzzer holds zufuzz's counter region; zufuzz must refuse, so the
# region libFuzzer reads and zeroes around every input is never freed. The
# campaign then runs its budget out, probing the region on every input.
# Under ASan (the sanitizer jobs), a freed region would be a
# heap-use-after-free the first time libFuzzer touched it.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

classify <- function(data) {
  if (length(data) >= 1L && data[[1L]] == as.raw(0x7a)) {
    return("z")
  }
  "other"
}
instrument("classify")

tried <- FALSE
fuzz(
  function(data) {
    if (!tried) {
      tried <<- TRUE
      outcome <- tryCatch(
        {
          uninstrument()
          "uninstrument() ran"
        },
        zufuzz_region_in_use = function(e) "uninstrument() was refused"
      )
      message("zufuzz fixture: ", outcome)
    }
    classify(data)
  },
  engine = "libfuzzer"
)
