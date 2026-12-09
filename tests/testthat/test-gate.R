# Stage E2: the fingerprint gate (zufuzz design §9). With
# ZUFUZZ_EXPECT_FINGERPRINT set, an R error with another fingerprint is a
# normal outcome: the callback returns and the campaign goes on, so that
# minimizing one bug cannot walk into another. The oracle is the fixture's
# two fingerprints as run-once computes them.

za <- function() charToRaw("za")
zb <- function() charToRaw("zb")

test_that("the fixture's two errors have two fingerprints", {
  skip_without_installed_companion()
  fp_a <- run_once_fingerprint("harness-gate.R", za())
  fp_b <- run_once_fingerprint("harness-gate.R", zb())
  expect_match(fp_a, "^[0-9a-f]{40}$")
  expect_match(fp_b, "^[0-9a-f]{40}$")
  expect_false(identical(fp_a, fp_b))
})

test_that("the gate aborts only on the expected error", {
  skip_without_installed_companion()
  fp <- list(
    za = run_once_fingerprint("harness-gate.R", za()),
    zb = run_once_fingerprint("harness-gate.R", zb())
  )
  # Each run puts the other error first: libFuzzer runs individual files
  # in order, so reaching the expected one at all means the bridge returned
  # from the first.
  for (expected in c("za", "zb")) {
    other <- setdiff(c("za", "zb"), expected)
    wd <- campaign_dir()
    files <- input_files(wd, list(charToRaw(other), charToRaw(expected)))
    res <- run_harness(
      "harness-gate.R",
      files,
      env = c(ZUFUZZ_EXPECT_FINGERPRINT = fp[[expected]]),
      wd = wd,
      corpus = FALSE,
      torture = TRUE
    )
    name <- paste0("crash-", sha1_of(charToRaw(expected)))
    expect_identical(res$status, 77L)
    expect_identical(res$artifacts, name)
    expect_identical(sidecar_of(res, name)$fingerprint, fp[[expected]])
    expect_match(res$stderr, paste0("Running: ", files[[1L]]), fixed = TRUE)
    expect_match(res$stderr, paste0("Running: ", files[[2L]]), fixed = TRUE)
    # One diagnostic, the expected error's; the other was never reported.
    expect_identical(
      lengths(regmatches(
        res$stderr,
        gregexpr("==zufuzz== Uncaught R error", res$stderr, fixed = TRUE)
      )),
      1L
    )
    expect_no_match(
      res$stderr,
      paste0("error ", toupper(substr(other, 2, 2))),
      fixed = TRUE
    )
  }
})

test_that("with no input matching the expected fingerprint, nothing is found", {
  skip_without_installed_companion()
  wd <- campaign_dir()
  res <- run_harness(
    "harness-gate.R",
    input_files(wd, list(za(), zb(), charToRaw("ok"))),
    env = c(ZUFUZZ_EXPECT_FINGERPRINT = strrep("0", 40)),
    wd = wd,
    corpus = FALSE
  )
  expect_identical(res$status, 0L)
  expect_identical(res$artifacts, character())
  expect_no_match(res$stderr, "==zufuzz== Uncaught R error", fixed = TRUE)
  expect_match(res$stderr, "fuzzing was not performed", fixed = TRUE)
})

test_that("a finding's fingerprint is the same under the companion, AFL++ and replay()", {
  skip_without_installed_companion()
  # The companion's, from a campaign over a corpus holding "za".
  res <- run_harness(
    "harness-gate.R",
    "-runs=100",
    wd = campaign_dir(list(za())),
    torture = TRUE
  )
  name <- paste0("crash-", sha1_of(za()))
  expect_identical(res$status, 77L)
  expect_identical(res$artifacts, name)
  companion <- sidecar_of(res, name)$fingerprint
  expect_identical(companion, run_once_fingerprint("harness-gate.R", za()))

  # replay() of that artifact, run-once in a fresh process, as a user would.
  artifact <- file.path(res$artifact_dir, name)
  env <- harness_env(c(ZUFLF_TEST_ENGINE = "none"))
  withr::local_envvar(as.list(env[c(
    "ZUFLF_TEST_ENGINE",
    "ZUFLF_TEST_LIBS",
    "ZUFLF_TEST_PRELUDE"
  )]))
  replayed <- zufuzz::replay(fixture("harness-gate.R"), artifact, timeout = 120)
  expect_identical(replayed$outcome, "error")
  expect_identical(replayed$fingerprint, companion)
  expect_true(replayed$confirmed)

  # AFL++: afl-tmin runs the same bytes through AFL's fork server, with the
  # harness as zufuzz's worker (engine = "auto"), which writes the sidecar
  # on its first execution, of the whole input; the environment is what
  # zufuzz's own minimize() gives afl-tmin. Where AFL++ is installed:
  # R-CMD-check.yaml's afl-engine job.
  tmin <- Sys.which("afl-tmin")
  skip_if(!nzchar(tmin), "afl-tmin is not installed (afl-engine job)")
  afl_dir <- tempfile("zflf-afl-")
  dir.create(afl_dir)
  afl <- processx::run(
    tmin,
    c(
      "-i",
      artifact,
      "-o",
      file.path(afl_dir, "minimized"),
      "-t",
      "60000",
      "--",
      file.path(R.home("bin"), "Rscript"),
      "--vanilla",
      fixture("harness-gate.R")
    ),
    env = harness_env(c(
      ZUFLF_TEST_ENGINE = "auto",
      ZUFUZZ_ARTIFACT_DIR = afl_dir,
      R_NO_SEGV_HANDLER = "1",
      AFL_SKIP_BIN_CHECK = "1",
      AFL_SKIP_CPUFREQ = "1",
      AFL_NO_UI = "1"
    )),
    error_on_status = FALSE,
    timeout = 600
  )
  sidecar <- file.path(afl_dir, paste0(name, ".json"))
  expect_true(
    file.exists(sidecar),
    info = paste(afl$status, afl$stdout, afl$stderr, sep = "\n")
  )
  skip_if_not(file.exists(sidecar))
  worker <- jsonlite::read_json(sidecar, simplifyVector = TRUE)
  expect_identical(worker$engine, "afl")
  expect_identical(worker$fingerprint, companion)
})
