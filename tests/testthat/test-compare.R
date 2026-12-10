# zufuzz Stage 9: comparison forwarding, and Gate B's engine half (zufuzz
# roadmap). zufuzz rewrites comparisons into sites that hand their operands
# to the hook the bridge installs; the bridge forwards them to libFuzzer's
# __sanitizer_weak_hook_memcmp/memmem and __sanitizer_cov_trace_cmp8.
#
# The oracle for "guided" is an arm that cannot be: the same fixture with
# nothing instrumented (ZUFUZZ_NO_INSTRUMENT=1, libFuzzer's unguided
# baseline), and, for the comparisons, with coverage probes but no
# comparison sites (compare = FALSE). Every arm has the same -seed and
# -runs. Budgets are several times what seed 1 needs (measured
# 2026-12-10 on macOS: 1,000 to 3,000 runs per comparison target, 26,217
# for the nested prefix).

compare_run <- function(which, env = character(), runs = 20000L) {
  run_harness(
    "harness-compare.R",
    c("-seed=1", paste0("-runs=", runs)),
    env = c(ZUFLF_TEST_CMP = which, env)
  )
}

solved <- function(res, which) {
  grepl(paste0("zufuzz fixture: solved ", which), res$stderr, fixed = TRUE)
}

for (which in c("eq", "in", "switch", "grepl")) {
  local({
    which <- which
    test_that(paste0("the ", which, " fixture is solved through its hints"), {
      skip_without_installed_companion()
      guided <- compare_run(which)
      expect_identical(guided$status, 77L)
      expect_true(solved(guided, which))
      expect_length(guided$artifacts, 1L)

      # A magic value (for %in%, any member) is in the artifact itself.
      bytes <- readBin(
        file.path(guided$artifact_dir, guided$artifacts),
        "raw",
        1e4
      )
      text <- rawToChar(bytes[bytes >= as.raw(0x20) & bytes < as.raw(0x7f)])
      expect_match(
        text,
        "zufuzz-(secret|member|arm|needle)|alpha-key-one|omega-key-two"
      )
    })

    test_that(paste0("the ", which, " fixture is not solved unguided"), {
      skip_without_installed_companion()
      baseline <- compare_run(which, c(ZUFUZZ_NO_INSTRUMENT = "1"))
      expect_identical(baseline$status, 0L)
      expect_false(solved(baseline, which))
      expect_length(baseline$artifacts, 0L)
      expect_match(baseline$stderr, "Done 20000 runs", fixed = TRUE)

      coverage_only <- compare_run(which, c(ZUFLF_TEST_COMPARE = "false"))
      expect_identical(coverage_only$status, 0L)
      expect_false(solved(coverage_only, which))
      expect_match(
        coverage_only$stderr,
        "zufuzz fixture: comparisons 0",
        fixed = TRUE
      )
    })
  })
}

test_that("a finding through a comparison fingerprints as run-once does uninstrumented", {
  skip_without_installed_companion()
  guided <- compare_run("eq")
  expect_length(guided$artifacts, 1L)
  input <- readBin(
    file.path(guided$artifact_dir, guided$artifacts),
    "raw",
    1e4
  )
  companion_fp <- sidecar_of(guided, guided$artifacts)$fingerprint

  # The oracle: the same bytes, run once by zufuzz with nothing
  # instrumented, as replay() runs them.
  wd <- campaign_dir()
  oracle <- run_harness(
    "harness-compare.R",
    input_files(wd, list(input)),
    env = c(
      ZUFLF_TEST_CMP = "eq",
      ZUFLF_TEST_ENGINE = "none",
      ZUFUZZ_NO_INSTRUMENT = "1"
    ),
    wd = wd,
    corpus = FALSE
  )
  name <- paste0("crash-", sha1_of(input))
  expect_identical(oracle$artifacts, name)
  expect_identical(
    companion_fp,
    sidecar_of(oracle, name)$fingerprint
  )
})

test_that("Gate B: the nested prefix is solved by coverage, not unguided", {
  skip_without_installed_companion()
  args <- c("-seed=1", "-runs=200000")
  guided <- run_harness("harness-nested.R", args)
  expect_identical(guided$status, 77L)
  expect_match(guided$stderr, "reached the nested prefix", fixed = TRUE)
  expect_length(guided$artifacts, 1L)
  bytes <- readBin(
    file.path(guided$artifact_dir, guided$artifacts),
    "raw",
    1e4
  )
  expect_identical(bytes[1:4], charToRaw("zufz"))

  baseline <- run_harness(
    "harness-nested.R",
    args,
    env = c(ZUFUZZ_NO_INSTRUMENT = "1")
  )
  expect_identical(baseline$status, 0L)
  expect_length(baseline$artifacts, 0L)
  expect_match(baseline$stderr, "Done 200000 runs", fixed = TRUE)
})

test_that("zufuzz#74: uninstrument() during a campaign is refused", {
  skip_without_installed_companion()
  res <- run_harness("harness-region.R", c("-seed=1", "-runs=500"))
  expect_identical(res$status, 0L)
  expect_match(
    res$stderr,
    "zufuzz fixture: uninstrument() was refused",
    fixed = TRUE
  )
  expect_no_match(res$stderr, "ERROR: AddressSanitizer", fixed = TRUE)
  expect_match(res$stderr, "Done 500 runs", fixed = TRUE)
})
