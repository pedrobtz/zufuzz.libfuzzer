# Stage E1: native crashes, hangs and Ctrl-C under the bridge's signal
# reset (design section 4, "Signals" and "Timeouts, memory, interrupts").
# Each runs in a child; the oracle is the artifact libFuzzer leaves and
# its exit status.

zf <- charToRaw("zf")
all_six <- "SIGSEGV SIGILL SIGBUS SIGINT SIGUSR1 SIGUSR2"

for (signal in c("null", "ill", "bus")) {
  for (no_segv in c(TRUE, FALSE)) {
    test_that(
      sprintf(
        "a native %s crash is crash-<sha1> %s R's SIGSEGV handler",
        signal,
        if (no_segv) "without" else "with"
      ),
      {
        skip_without_installed_companion()
        env <- c(
          ZUFLF_TEST_NATIVE = signal,
          ZUFLF_TEST_NATIVE_LIB = native_fixture_lib()
        )
        if (no_segv) {
          env[["R_NO_SEGV_HANDLER"]] <- "1"
        }
        res <- run_harness(
          "harness-native.R",
          "-runs=100",
          env = env,
          wd = campaign_dir(list(zf)),
          torture = TRUE
        )
        name <- paste0("crash-", sha1_of(zf))
        expect_identical(res$status, 77L)
        expect_identical(res$artifacts, name)
        expect_identical(
          readBin(file.path(res$artifact_dir, name), "raw", 64L),
          zf
        )
        expect_match(
          res$stderr,
          "ERROR: libFuzzer: deadly signal",
          fixed = TRUE
        )
        # R installs its SIGSEGV, SIGILL and SIGBUS handler unless
        # R_NO_SEGV_HANDLER is set at startup, and its SIGINT, SIGUSR1 and
        # SIGUSR2 handlers always; a sanitizer runtime adds SIGSEGV and
        # SIGBUS. The bridge reports each it replaced, which is what a
        # fresh R has. Only R takes SIGILL, so it tells the two apart.
        replaced <- startup_handlers(no_segv)
        expect_identical(grepl("SIGILL", replaced, fixed = TRUE), !no_segv)
        expect_match(
          res$stderr,
          sprintf(
            "INFO: zufuzz: reset to SIG_DFL: %s; had a handler: %s\n",
            all_six,
            replaced
          ),
          fixed = TRUE
        )
      }
    )
  }
}

for (hang in c("repeat", "busy")) {
  test_that(sprintf("a %s hang is timeout-<sha1> under -timeout=2", hang), {
    skip_without_installed_companion()
    # Not under gctorture: a slowed ordinary input would time out first.
    res <- run_harness(
      "harness-hang.R",
      c("-timeout=2", "-runs=100"),
      env = c(
        ZUFLF_TEST_HANG = hang,
        ZUFLF_TEST_NATIVE_LIB = native_fixture_lib()
      ),
      wd = campaign_dir(list(zf))
    )
    name <- paste0("timeout-", sha1_of(zf))
    # libFuzzer's -timeout_exitcode, from its SIGALRM handler: no R
    # interrupt check is needed, so the C loop is caught as well.
    expect_identical(res$status, 70L)
    expect_identical(res$artifacts, name)
    expect_identical(readBin(file.path(res$artifact_dir, name), "raw", 64L), zf)
    # The alarm fires every timeout/2 + 1 seconds, so the report says when
    # it noticed, 2 seconds or more after the input started.
    expect_match(res$stderr, "ERROR: libFuzzer: timeout after [0-9]+ seconds")
    expect_match(res$stderr, "and the timeout value is 2 ", fixed = TRUE)
  })
}

test_that("SIGINT stops the campaign cleanly", {
  skip_without_installed_companion()
  wd <- campaign_dir()
  err <- file.path(wd, "stderr.log")
  p <- processx::process$new(
    file.path(R.home("bin"), "Rscript"),
    c("--vanilla", fixture("harness-pass.R"), "corpus", "-max_total_time=120"),
    env = harness_env(),
    wd = wd,
    stderr = err,
    cleanup_tree = TRUE
  )
  on.exit(p$kill_tree(), add = TRUE)
  started <- function() {
    file.exists(err) && any(grepl("INITED", readLines(err, warn = FALSE)))
  }
  deadline <- Sys.time() + 120
  while (!started() && p$is_alive() && Sys.time() < deadline) {
    Sys.sleep(0.2)
  }
  expect_true(started())

  p$interrupt()
  p$wait(60000)

  expect_false(p$is_alive())
  # libFuzzer's -interrupted_exitcode, from its own SIGINT handler: R's
  # would only have set R's interrupt flag.
  expect_identical(p$get_exit_status(), 72L)
  log <- paste(readLines(err, warn = FALSE), collapse = "\n")
  expect_match(log, "libFuzzer: run interrupted; exiting", fixed = TRUE)
  expect_match(log, "stat::number_of_executed_units:", fixed = TRUE)
  expect_length(campaign_result(0L, "", wd)$artifacts, 0L)
})
