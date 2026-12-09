# Stage E2: coverage_out under the companion (zufuzz design §6). The bridge
# sums the counters across inputs and has zufuzz rewrite the report when
# the sums change, so the report is current however the campaign ends. The
# oracle is zufuzz's run-once coverage_out over the inputs that completed.

coverage_report <- function(engine, inputs, args = character()) {
  wd <- campaign_dir()
  out <- file.path(wd, "coverage.json")
  res <- run_harness(
    "harness-coverage.R",
    c(input_files(wd, inputs), args),
    env = c(ZUFLF_TEST_ENGINE = engine, ZUFLF_TEST_COVERAGE = out),
    wd = wd,
    corpus = FALSE
  )
  res$report <- if (file.exists(out)) {
    jsonlite::read_json(out, simplifyVector = TRUE)
  }
  # Renamed into place: no half-written report is ever left beside it.
  res$leftovers <- list.files(wd, pattern = "^\\.coverage-", all.files = TRUE)
  res
}

a <- function() charToRaw("a")
zz <- function() charToRaw("zz")

test_that("coverage_out on a clean exit equals run-once's", {
  skip_without_installed_companion()
  companion <- coverage_report("libfuzzer", list(a(), zz(), a()))
  oracle <- coverage_report("none", list(a(), zz(), a()))
  expect_identical(companion$status, 0L)
  expect_false(is.null(oracle$report))
  expect_identical(companion$report, oracle$report)
  expect_identical(companion$leftovers, character())
  # Counts, not only reach: the first `if` ran three times.
  expect_identical(max(companion$report$sites$hits), 3L)
})

test_that("coverage_out on a finding includes the finding's input", {
  skip_without_installed_companion()
  inputs <- list(a(), zz(), zf)
  companion <- coverage_report("libfuzzer", inputs)
  oracle <- coverage_report("none", inputs)
  # The bridge aborted on "zf" (no artifact: libFuzzer's individual-files
  # mode saves none, zufuzz's sidecar is there).
  expect_false(identical(companion$status, 0L))
  expect_match(companion$stderr, "==zufuzz== Uncaught R error", fixed = TRUE)
  expect_identical(companion$report, oracle$report)
  expect_identical(companion$leftovers, character())
})

test_that("coverage_out on a timeout covers the inputs before it", {
  skip_without_installed_companion()
  # "zh" hangs; libFuzzer's alarm ends the process with _Exit(), which no
  # exit handler survives.
  companion <- coverage_report(
    "libfuzzer",
    list(a(), zz(), charToRaw("zh")),
    "-timeout=3"
  )
  oracle <- coverage_report("none", list(a(), zz()))
  expect_match(companion$stderr, "ERROR: libFuzzer: timeout", fixed = TRUE)
  expect_identical(companion$report, oracle$report)
  expect_identical(companion$leftovers, character())
})

test_that("a timeout on the first input leaves run-once's empty report", {
  skip_without_installed_companion()
  companion <- coverage_report("libfuzzer", list(charToRaw("zh")), "-timeout=3")
  oracle <- coverage_report("none", list())
  expect_match(companion$stderr, "ERROR: libFuzzer: timeout", fixed = TRUE)
  expect_false(is.null(oracle$report))
  expect_identical(companion$report$summary$reached, 0L)
  expect_identical(companion$report, oracle$report)
})

test_that("a coverage_out that cannot be written is said, and the campaign goes on", {
  skip_without_installed_companion()
  wd <- campaign_dir()
  # A directory where the report should be: the rename onto it fails.
  out <- file.path(wd, "coverage.json")
  dir.create(file.path(out, "occupied"), recursive = TRUE)
  res <- run_harness(
    "harness-coverage.R",
    input_files(wd, list(a(), zz())),
    env = c(ZUFLF_TEST_ENGINE = "libfuzzer", ZUFLF_TEST_COVERAGE = out),
    wd = wd,
    corpus = FALSE
  )
  expect_identical(res$status, 0L)
  expect_match(res$stderr, "==zufuzz== cannot write coverage_out", fixed = TRUE)
  expect_match(res$stderr, "Running: in-2", fixed = TRUE)
})

test_that("the sums saturate at 255, as run-once's counters do", {
  skip_without_installed_companion()
  # The loop's site is hit as often as the first byte says, under 256 per
  # input, so libFuzzer's per-input counter never wraps: 2 x 127 = 254,
  # 3 x 85 = 255 and 2 x 128 = 256, which saturates.
  loop <- function(n) as.raw(c(n, 0x6e))
  for (case in list(
    list(inputs = list(loop(127), loop(127)), hits = 254L),
    list(inputs = list(loop(85), loop(85), loop(85)), hits = 255L),
    list(inputs = list(loop(128), loop(128)), hits = 255L)
  )) {
    companion <- coverage_report("libfuzzer", case$inputs)
    oracle <- coverage_report("none", case$inputs)
    expect_identical(companion$status, 0L)
    expect_identical(companion$report, oracle$report)
    expect_identical(max(companion$report$sites$hits), case$hits)
  }
})
