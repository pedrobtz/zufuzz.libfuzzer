# Stage E1: the re-exec wrapper and the engine's refusals, in this process:
# nothing here reaches the driver.

test_that("the wrapper hands the harness and every argument to Rscript verbatim", {
  skip_on_os("windows")
  dir <- withr::local_tempdir()
  # A stand-in Rscript that prints what it was given and the one variable
  # the wrapper sets: the shell is the oracle for the quoting.
  fake <- file.path(dir, "fake-rscript")
  writeLines(
    c(
      "#!/bin/sh",
      "printf '%s\\n' \"R_NO_SEGV_HANDLER=$R_NO_SEGV_HANDLER\"",
      "for a in \"$@\"; do printf '[%s]\\n' \"$a\"; done"
    ),
    fake
  )
  Sys.chmod(fake, "0755")
  harness <- file.path(dir, "it's a härness $HOME `x`.R")
  path <- file.path(dir, "bin", "abc.sh")

  out <- write_wrapper(path, harness, rscript = fake)

  expect_identical(out, normalizePath(path))
  expect_true(file.access(out, 1L) == 0L)
  res <- processx::run(
    out,
    c("-runs=5", "a b", "it's", "é"),
    env = c(Sys.getenv()[setdiff(names(Sys.getenv()), "R_NO_SEGV_HANDLER")]),
    error_on_status = FALSE
  )
  expect_identical(res$status, 0L)
  expect_identical(
    strsplit(res$stdout, "\n", fixed = TRUE)[[1L]],
    c(
      "R_NO_SEGV_HANDLER=1",
      "[--vanilla]",
      paste0("[", enc2utf8(harness), "]"),
      "[-runs=5]",
      "[a b]",
      "[it's]",
      "[é]"
    )
  )
})

test_that("the wrapper is replaced whole, and names the real Rscript", {
  dir <- withr::local_tempdir()
  path <- file.path(dir, "w.sh")
  write_wrapper(path, "/first.R")
  write_wrapper(path, "/second.R")
  lines <- readLines(path)
  expect_identical(sum(grepl("^exec ", lines)), 1L)
  expect_match(
    lines[grepl("^exec ", lines)],
    "'/second.R' \"$@\"",
    fixed = TRUE
  )
  expect_match(
    lines[grepl("^exec ", lines)],
    shell_quote(file.path(R.home("bin"), "Rscript")),
    fixed = TRUE
  )
  # No temporary file is left beside it.
  expect_identical(list.files(dir, all.files = TRUE, no.. = TRUE), "w.sh")
})

test_that("a wrapper that cannot be written is refused by class", {
  dir <- withr::local_tempdir()
  blocker <- file.path(dir, "file")
  writeLines("not a directory", blocker)
  expect_error(
    write_wrapper(file.path(blocker, "bin", "w.sh"), "/h.R"),
    "cannot create",
    class = "zufuzz_libfuzzer_error"
  )
  # The wrapper's own path taken by a directory that is not empty: the
  # rename fails, and the temporary file is removed.
  taken <- file.path(dir, "taken.sh")
  dir.create(taken)
  writeLines("x", file.path(taken, "inside"))
  expect_error(
    write_wrapper(taken, "/h.R"),
    "cannot write the re-exec wrapper",
    class = "zufuzz_libfuzzer_error"
  )
  expect_identical(
    sort(list.files(dir, all.files = TRUE, no.. = TRUE)),
    c("file", "taken.sh")
  )
})

test_that("the wrapper's text does not depend on the locale", {
  dir <- withr::local_tempdir()
  harness <- file.path(dir, "härness 1234567890.R")
  written <- vapply(
    c("C", "en_US.UTF-8"),
    function(loc) {
      path <- file.path(dir, paste0(make.names(loc), ".sh"))
      withr::with_locale(
        c(LC_CTYPE = loc, LC_COLLATE = loc),
        withr::with_options(
          list(OutDec = ",", scipen = -5, digits = 3),
          write_wrapper(path, harness)
        )
      )
      rawToChar(readBin(path, "raw", 1e4))
    },
    character(1)
  )
  expect_identical(written[[1L]], written[[2L]])
  expect_match(written[[1L]], enc2utf8(harness), fixed = TRUE, useBytes = TRUE)
})

test_that("shell_quote() makes one shell word of anything", {
  words <- c("", "plain", "a b", "it's", "''", "$HOME", "`id`", "\\", "é")
  res <- processx::run(
    "/bin/sh",
    c(
      "-c",
      paste(
        "for a in",
        paste(shell_quote(words), collapse = " "),
        "; do printf '[%s]\\n' \"$a\"; done"
      )
    ),
    error_on_status = FALSE
  )
  expect_identical(
    strsplit(res$stdout, "\n", fixed = TRUE)[[1L]],
    paste0("[", words, "]")
  )
})

test_that("the engine refuses to run without a harness script", {
  f <- function(bytes) FALSE
  for (harness in list(NA_character_, NULL, c("a", "b"), 1)) {
    expect_error(
      libfuzzer_engine(f, character(), harness, "w.sh"),
      class = "zufuzz_libfuzzer_no_harness"
    )
  }
  expect_error(
    libfuzzer_engine(f, character(), "/h.R", NA_character_),
    class = "zufuzz_libfuzzer_no_harness"
  )
})

test_that("the driver's argv turns libFuzzer's leak re-runs off, before any other flag", {
  # Gate A: under a sanitizer runtime libFuzzer re-runs every input R
  # allocated in; -detect_leaks=0 first, and a user's later
  # -detect_leaks=1 still wins (libFuzzer's flags are last-wins).
  expect_identical(
    driver_argv("/w.sh", c("-runs=5", "corpus", "-detect_leaks=1")),
    c("/w.sh", "-detect_leaks=0", "-runs=5", "corpus", "-detect_leaks=1")
  )
  expect_identical(
    driver_argv("/w.sh", character()),
    c("/w.sh", "-detect_leaks=0")
  )
})
