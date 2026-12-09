# Stage E1: -fork, -jobs and -minimize_crash re-execute argv[0], which is
# the wrapper the engine writes (design section 4, "Timeouts, memory,
# interrupts"). The oracle is libFuzzer's own log, naming the wrapper as
# the command it ran, and the artifacts the re-executed harnesses left.

# The wrapper zufuzz names for a harness: .zufuzz/bin/<sha1 of its path>.sh.
expected_wrapper <- function(wd, harness) {
  file.path(
    wd,
    ".zufuzz",
    "bin",
    paste0(sha1_of(charToRaw(enc2utf8(fixture(harness)))), ".sh")
  )
}

test_that("-fork with -ignore_crashes keeps going and collects several crashes", {
  skip_without_installed_companion()
  wd <- campaign_dir(list(charToRaw(strrep("a", 64L))))
  # The dictionary makes "zf" a likely insertion, so each forked job finds
  # a crash within a few dozen runs; its other words make it rare enough
  # that the 2000 runs take a few dozen jobs, not hundreds.
  res <- run_harness(
    "harness-error.R",
    c(
      "-fork=1",
      "-ignore_crashes=1",
      "-runs=2000",
      paste0("-dict=", fixture("zf.dict")),
      "-verbosity=2"
    ),
    wd = wd
  )
  # The parent exits with the last job's code (FuzzerFork.cpp, "Use the
  # exit code from the last child process"): 0 or 77 by which job was last,
  # and on macOS the raw system() status, 77 << 8, which exit() truncates to
  # 0. So the status is checked against what libFuzzer says it exits with;
  # the artifacts are the evidence (zufuzz design section 12).
  said <- as.integer(sub(
    "^INFO: exiting: (-?[0-9]+) .*",
    "\\1",
    log_line(res$stderr, "^INFO: exiting: ")
  ))
  expect_false(is.na(said))
  expect_identical(res$status, bitwAnd(said, 255L))
  expect_match(
    res$stderr,
    "INFO: -fork=1: fuzzing in separate process(s)",
    fixed = TRUE
  )
  # Each job is the wrapper, re-executing the harness.
  wrapper <- expected_wrapper(wd, "harness-error.R")
  expect_match(res$stderr, paste0("Created: ", wrapper, " "), fixed = TRUE)
  # Several distinct findings, each an input beginning "zf", each with the
  # sidecar zufuzz wrote in the job before it aborted.
  crashes <- grep("^crash-", res$artifacts, value = TRUE)
  expect_gte(length(crashes), 3L)
  for (name in crashes) {
    bytes <- readBin(file.path(res$artifact_dir, name), "raw", 1e5)
    expect_identical(bytes[1:2], charToRaw("zf"))
    expect_identical(name, paste0("crash-", sha1_of(bytes)))
    expect_true(file.exists(file.path(res$artifact_dir, paste0(name, ".json"))))
  }
})

test_that("-jobs=2 runs each job through the wrapper", {
  skip_without_installed_companion()
  wd <- campaign_dir()
  res <- run_harness("harness-pass.R", c("-jobs=2", "-runs=10"), wd = wd)
  expect_identical(res$status, 0L)
  wrapper <- expected_wrapper(wd, "harness-pass.R")
  for (job in 0:1) {
    expect_match(
      res$stderr,
      sprintf("%s .* >fuzz-%d.log 2>&1", wrapper, job)
    )
    expect_match(
      res$stderr,
      sprintf("Job %d exited with exit code 0", job),
      fixed = TRUE
    )
    log <- paste(
      readLines(file.path(wd, sprintf("fuzz-%d.log", job))),
      collapse = "\n"
    )
    expect_match(log, "Done 10 runs", fixed = TRUE)
    # The wrapper set R_NO_SEGV_HANDLER, so the job's R installed no
    # SIGSEGV, SIGILL or SIGBUS handler for the bridge to replace; the
    # parent's, started without it, did. A sanitizer runtime's SIGSEGV and
    # SIGBUS handlers are in both; only R takes SIGILL.
    expect_match(
      log,
      sprintf("had a handler: %s\n", startup_handlers(TRUE)),
      fixed = TRUE
    )
  }
  expect_match(
    res$stderr,
    sprintf("had a handler: %s\n", startup_handlers(FALSE)),
    fixed = TRUE
  )
  expect_no_match(startup_handlers(TRUE), "SIGILL", fixed = TRUE)
  expect_match(startup_handlers(FALSE), "SIGILL", fixed = TRUE)
})

test_that("-minimize_crash re-executes through the wrapper down to the minimal input", {
  skip_without_installed_companion()
  wd <- campaign_dir()
  input <- file.path(wd, "crash-input")
  writeBin(charToRaw("zfAAAAAAAAAAAAAA"), input)
  out <- file.path(wd, "minimized")
  res <- run_harness(
    "harness-error.R",
    c(
      "-minimize_crash=1",
      "-runs=1000",
      paste0("-exact_artifact_path=", out),
      input
    ),
    wd = wd,
    corpus = FALSE
  )
  expect_identical(res$status, 0L)
  wrapper <- expected_wrapper(wd, "harness-error.R")
  expect_match(
    res$stderr,
    paste0("CRASH_MIN: executing: ", wrapper, " "),
    fixed = TRUE
  )
  # The fixture's shortest crashing input is its prefix.
  expect_identical(readBin(out, "raw", 64L), charToRaw("zf"))
  expect_match(res$stderr, "CRASH_MIN: failed to minimize beyond", fixed = TRUE)
})
