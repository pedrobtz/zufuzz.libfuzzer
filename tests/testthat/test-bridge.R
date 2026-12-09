# Stage E1: the bridge's callback, run as libFuzzer campaigns in child
# processes (a campaign ends its process). Each fixture's findings are
# known in advance, so the oracle is the fixture's own input and its SHA-1.

test_that("an escaped R error is crash-<sha1> of the input, with the diagnostic", {
  skip_without_installed_companion()
  res <- run_harness(
    "harness-error.R",
    "-runs=100",
    wd = campaign_dir(list(zf)),
    torture = TRUE
  )
  name <- paste0("crash-", sha1_of(zf))

  # libFuzzer's -error_exitcode, after its SIGABRT handler saved the input.
  expect_identical(res$status, 77L)
  expect_identical(res$artifacts, name)
  expect_identical(
    readBin(file.path(res$artifact_dir, name), "raw", 64L),
    zf
  )
  # libFuzzer wrote it (zufuzz wrote the same bytes first, with a sidecar).
  expect_match(
    res$stderr,
    paste0("Test unit written to .zufuzz/artifacts/", name),
    fixed = TRUE
  )
  expect_match(res$stderr, "ERROR: libFuzzer: deadly signal", fixed = TRUE)
  # zufuzz's diagnostic, before the abort.
  expect_match(res$stderr, "==zufuzz== Uncaught R error", fixed = TRUE)
  expect_match(res$stderr, "magic prefix reached", fixed = TRUE)
  sidecar <- jsonlite::read_json(file.path(
    res$artifact_dir,
    paste0(name, ".json")
  ))
  expect_identical(sidecar$engine, "libfuzzer")
  expect_identical(sidecar$sha1, sha1_of(zf))
})

test_that("an R error outside the target is caught and aborts", {
  skip_without_installed_companion()
  # before_each runs outside zufuzz's tryCatch(): R_tryCatchError() in the
  # bridge catches it before R's top level would exit() the process.
  res <- run_harness(
    "harness-escape.R",
    "-runs=100",
    env = c(ZUFLF_TEST_ESCAPE = "before_each"),
    torture = TRUE
  )
  # libFuzzer runs the empty input first, and before_each fails on it.
  name <- paste0("crash-", sha1_of(raw(0)))
  expect_identical(res$status, 77L)
  expect_identical(res$artifacts, name)
  expect_identical(file.size(file.path(res$artifact_dir, name)), 0)
  expect_match(res$stderr, "==zufuzz== Uncaught R error", fixed = TRUE)
  expect_match(res$stderr, "before_each failed", fixed = TRUE)
  expect_match(res$stderr, "raised outside the target", fixed = TRUE)
})

test_that("a jump out of R that is no error stops at the bridge", {
  skip_without_installed_companion()
  # invokeRestart("abort") is a longjmp no tryCatch(error =) sees;
  # R_UnwindProtect() stops it before libFuzzer's C++ frames.
  res <- run_harness(
    "harness-escape.R",
    "-runs=100",
    env = c(ZUFLF_TEST_ESCAPE = "restart"),
    wd = campaign_dir(list(zf)),
    torture = TRUE
  )
  name <- paste0("crash-", sha1_of(zf))
  expect_identical(res$status, 77L)
  expect_identical(res$artifacts, name)
  expect_match(res$stderr, "R unwound out of the fuzz target", fixed = TRUE)
  expect_match(res$stderr, "ERROR: libFuzzer: deadly signal", fixed = TRUE)
})

test_that("quit() in the target is a crash, through libFuzzer's exit handler", {
  skip_without_installed_companion()
  # What it does, recorded: quit() runs R's exit path and then exit(), and
  # libFuzzer's atexit handler, seeing the user callback still running,
  # saves the input and replaces the harness's status with its own.
  res <- run_harness(
    "harness-escape.R",
    "-runs=100",
    env = c(ZUFLF_TEST_ESCAPE = "quit"),
    wd = campaign_dir(list(zf)),
    torture = TRUE
  )
  name <- paste0("crash-", sha1_of(zf))
  expect_identical(res$status, 77L)
  expect_identical(res$artifacts, name)
  expect_identical(readBin(file.path(res$artifact_dir, name), "raw", 64L), zf)
  expect_match(res$stderr, "ERROR: libFuzzer: fuzz target exited", fixed = TRUE)
  # Not an R error: zufuzz wrote no diagnostic and no sidecar.
  expect_no_match(res$stderr, "==zufuzz== Uncaught R error", fixed = TRUE)
  expect_false(file.exists(file.path(res$artifact_dir, paste0(name, ".json"))))
})

test_that("with nothing instrumented the campaign is the unguided baseline", {
  skip_without_installed_companion()
  res <- run_harness("harness-pass.R", "-runs=100", torture = TRUE)
  expect_identical(res$status, 0L)
  expect_length(res$artifacts, 0L)
  # Design section 4, "Unguided baseline": the warning is the signal and
  # stays visible, and the run goes on to its budget.
  expect_match(
    res$stderr,
    "WARNING: no interesting inputs were found so far. Is the code instrumented for coverage?",
    fixed = TRUE
  )
  expect_match(res$stderr, "Done 100 runs", fixed = TRUE)
  expect_match(res$stderr, "stat::number_of_executed_units: 100", fixed = TRUE)
  # No region: nothing was registered.
  expect_no_match(res$stderr, "inline 8-bit counters", fixed = TRUE)
})

test_that("zufuzz's region is registered as one module, one counter a site", {
  skip_without_installed_companion()
  res <- run_harness("harness-instrumented.R", c("-runs=100", "-seed=1"))
  expect_identical(res$status, 0L)
  sites <- as.integer(sub(
    ".*sites ",
    "",
    log_line(res$stderr, "^zufuzz fixture: sites [0-9]+$")
  ))
  expect_gt(sites, 0L)
  expect_match(
    res$stderr,
    sprintf("INFO: Loaded 1 modules   (%d inline 8-bit counters)", sites),
    fixed = TRUE
  )
  expect_match(
    res$stderr,
    sprintf("INFO: Loaded 1 PC tables (%d PCs)", sites),
    fixed = TRUE
  )
  # The guided run sees coverage, which the baseline above never does.
  expect_match(res$stderr, "INITED cov: [1-9]")
  expect_no_match(res$stderr, "no interesting inputs", fixed = TRUE)
})

test_that("the driver entry point refuses bad arguments before starting", {
  skip_without_installed_companion()
  # In a child: a refusal that went missing would start a campaign.
  res <- run_driver_calls(c(
    "character(0), f, NULL",
    "1, f, NULL",
    "c('x', NA), f, NULL",
    "'x', 'not a function', NULL",
    "'x', NULL, NULL",
    "'x', f, 'not a function'",
    "'x', f, 1"
  ))
  expect_identical(res$status, 0L)
  expect_identical(
    res$lines,
    c(
      "error: argv must be a character vector with argv[0] first",
      "error: argv must be a character vector with argv[0] first",
      "error: argv must not contain NA",
      "error: run_input must be a function",
      "error: run_input must be a function",
      "error: coverage must be a function or NULL",
      "error: coverage must be a function or NULL"
    )
  )
})

test_that("the driver runs once per process", {
  skip_without_installed_companion()
  # -help=1 is the one flag that returns from the driver, so a second call
  # can be made, and is refused.
  res <- run_driver_calls(c(
    "c('zflf', '-help=1'), f, NULL",
    "c('zflf', '-help=1'), f, NULL"
  ))
  expect_identical(res$status, 0L)
  expect_identical(
    res$lines,
    c(
      "value: 0",
      "error: the libFuzzer driver has already run in this process"
    )
  )
})
