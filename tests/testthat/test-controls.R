# Stage E2: before_each, rng_seed and gc_torture in the in-process callback
# (zufuzz design §4, "R-level determinism aids"). The oracle is zufuzz's
# run-once over the same inputs: the same fixture, engine "none".

controls_log <- function(engine, inputs) {
  wd <- campaign_dir()
  log <- file.path(wd, "controls.log")
  res <- run_harness(
    "harness-controls.R",
    # gc_torture(7) makes an input slow: past zufuzz's 25-second
    # -timeout on R-devel built with constant checking (cran-special's
    # rcnst, PR #19). The timeout is not what this test is about.
    c(
      input_files(wd, inputs),
      if (identical(engine, "libfuzzer")) "-timeout=600"
    ),
    env = c(ZUFLF_TEST_ENGINE = engine, ZUFLF_TEST_LOG = log),
    wd = wd,
    corpus = FALSE
  )
  testthat::expect_identical(res$status, 0L, label = res$stderr)
  readLines(log)
}

test_that("before_each, rng_seed and gc_torture act per input as run-once's do", {
  skip_without_installed_companion()
  inputs <- list(charToRaw("a"), charToRaw("b"), charToRaw("a"))
  companion <- controls_log("libfuzzer", inputs)
  oracle <- controls_log("none", inputs)

  expect_identical(companion, oracle)
  # And what the oracle says, spelled out: before_each once per input, the
  # target under gctorture2(7), and the RNG restored to set.seed(42)'s
  # state before each input, so every input draws the same number.
  expect_length(companion, 3L)
  expect_identical(
    sub(" draw=.*", "", companion),
    c(
      "a before_each=1 torture=7",
      "b before_each=2 torture=7",
      "a before_each=3 torture=7"
    )
  )
  set.seed(42L)
  draw <- sprintf("draw=%.17g", stats::runif(1L))
  expect_identical(sub(".* draw=", "draw=", companion), rep(draw, 3L))
})
