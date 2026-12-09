# Gate A's outcome comparison (tests/testthat/test-gate-a.R) on the
# installed package, for tools/ci/platform.sh. Fails on a failure, and on a
# skip other than the ASan half's on a platform that is not Linux: a
# campaign test that skipped would be a platform left unchecked.
res <- as.data.frame(testthat::test_dir(
  "tests/testthat",
  filter = "gate-a|helper-harness",
  package = "zufuzz.libfuzzer",
  load_package = "installed",
  reporter = "summary",
  stop_on_failure = FALSE
))
linux <- identical(Sys.info()[["sysname"]], "Linux")
allowed <- if (linux) {
  character()
} else {
  c(
    grep("ASan preloaded", res$test, value = TRUE, fixed = TRUE),
    "Gate A's ASan preload is a sanitizer runtime in the child, and only there"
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
