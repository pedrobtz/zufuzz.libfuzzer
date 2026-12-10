# Gate A's outcome comparison (tests/testthat/test-gate-a.R) and Stage
# E3's Configuration B (tests/testthat/test-preload.R) on the installed
# package, for tools/ci/platform.sh. Fails on a failure, and on a skip the
# platform does not excuse: the ASan half and Configuration B off Linux,
# the macOS SIP test off macOS, and the sanitizer-runtime test, which only
# a sanitizer job's R can run. A campaign test that skipped would be a
# platform left unchecked.
res <- as.data.frame(testthat::test_dir(
  "tests/testthat",
  filter = "gate-a|helper-harness|preload",
  package = "zufuzz.libfuzzer",
  load_package = "installed",
  reporter = "summary",
  stop_on_failure = FALSE
))
linux <- identical(Sys.info()[["sysname"]], "Linux")
sanitizer_only <- paste(
  "in an R with a sanitizer runtime, the check names where the",
  "callbacks went"
)
allowed <- if (linux) {
  c(
    sanitizer_only,
    "on macOS, what DYLD_INSERT_LIBRARIES does is recorded"
  )
} else {
  c(
    grep("ASan preloaded", res$test, value = TRUE, fixed = TRUE),
    "Gate A's ASan preload is a sanitizer runtime in the child, and only there",
    sanitizer_only,
    "with the preload, a target's counters reach libFuzzer",
    "without the preload, ASan keeps the counters and the check says so",
    "with the preload and no instrumented target, the check says so",
    "-workers without -jobs runs inputs here, so the check is on (#23)",
    "-fork given input files runs them here, so the check is on (#23)"
  )
}
bad_skip <- res$skipped & !(res$test %in% allowed)
failed <- res$failed > 0L | res$error
cat(sprintf(
  "\n%d tests, %d failed, %d skipped (%d of them not allowed here)\n",
  nrow(res),
  sum(failed),
  sum(res$skipped),
  sum(bad_skip)
))
if (any(bad_skip)) {
  cat(
    "Skipped where it must run:\n",
    paste0("  ", res$test[bad_skip], "\n"),
    sep = ""
  )
}
if (any(failed) || any(bad_skip) || nrow(res) == 0L) {
  quit(status = 1L)
}
