# Stage E2: zufuzz's minimize() runs libFuzzer's -minimize_crash through the
# companion first (zufuzz design §9), under the fingerprint gate, and
# finishes with its own gated reducer. The fixture's "long" error holds
# from 6 bytes up and a different one, "short", below: the oracle for where
# a gated minimizer must stop.

test_that("minimize() runs -minimize_crash under the gate and stops at the bug's edge", {
  skip_without_installed_companion()
  wd <- campaign_dir()
  log <- file.path(wd, "targets.log")
  finding <- file.path(wd, "crash-long")
  writeBin(charToRaw("aaaaaaaaaaaa"), finding)
  # The children are zufuzz's, started from this process's environment:
  # the fixture's settings, and under a sanitizer job a UBSan log_path in
  # `wd` (harness_env()), since every crash libFuzzer reports prints its
  # stack through the sanitizer runtime. Its reports are read back below.
  env <- harness_env(c(ZUFLF_TEST_LOG = log), wd = wd)
  keep <- intersect(
    c(
      "ZUFLF_TEST_LOG",
      "ZUFLF_TEST_LIBS",
      "ZUFLF_TEST_PRELUDE",
      "UBSAN_OPTIONS"
    ),
    names(env)
  )
  withr::local_envvar(as.list(env[keep]))
  harness <- fixture("harness-shrink.R")
  # replay() and the minimizer's first process run in the caller's working
  # directory, where a libFuzzer harness writes its wrapper.
  withr::local_dir(wd)

  # The finding's sidecar, as a campaign would have written it.
  first <- zufuzz::replay(harness, finding, timeout = 120)
  expect_identical(first$outcome, "error")
  sidecar <- list(fingerprint = first$fingerprint, kind = "crash")
  jsonlite::write_json(sidecar, paste0(finding, ".json"), auto_unbox = TRUE)
  unlink(log)

  result <- zufuzz::minimize(harness, finding, runs = 200, timeout = 120)

  expect_true(is.na(result$refused))
  minimized <- readBin(result$minimized, "raw", 64L)
  expect_length(minimized, 6L)
  expect_identical(result$stats$fingerprint, first$fingerprint)

  # What libFuzzer's minimizer ran, from the fixture's log: steps started
  # with -minimize_crash_internal_step=1 ...
  calls <- utils::read.table(log, col.names = c("pid", "step", "length"))
  steps <- calls[calls$step == 1L, ]
  expect_gt(nrow(steps), 0L)
  # ... and in them, inputs of 2 to 5 bytes, the other error, after which
  # the same process went on: the bridge returned instead of aborting.
  short <- steps$length >= 2L & steps$length <= 5L
  expect_true(any(short))
  went_on <- vapply(
    split(short, steps$pid),
    function(s) any(s[-length(s)]),
    logical(1)
  )
  expect_true(any(went_on))
  expect_identical(campaign_result(0L, "", wd)$ubsan, character())
})
