# The helpers that decide whether a campaign test runs, and what it reads.
# A helper that wrongly skipped would turn every campaign test green.

test_that("campaign tests run, rather than skip, on CI", {
  skip_if_not(
    identical(Sys.getenv("CI"), "true"),
    "only CI promises an installed or installable copy"
  )
  expect_false(is.na(companion_lib()))
})

test_that("an installed copy is current only with the namespace's own functions", {
  withr::local_envvar(R_COVR = NA)
  ns <- asNamespace("zufuzz.libfuzzer")
  fns <- Filter(
    function(nm) is.function(get(nm, envir = ns)),
    ls(ns, all.names = TRUE)
  )
  # A library holding a lazy-load database of `env`, as R CMD INSTALL
  # writes one.
  library_of <- function(env) {
    lib <- withr::local_tempdir(.local_envir = parent.frame())
    dir.create(file.path(lib, "zufuzz.libfuzzer", "R"), recursive = TRUE)
    tools:::makeLazyLoadDB(
      env,
      file.path(lib, "zufuzz.libfuzzer", "R", "zufuzz.libfuzzer")
    )
    lib
  }
  copy <- function() {
    env <- new.env()
    for (nm in fns) {
      assign(nm, get(nm, envir = ns), envir = env)
    }
    env
  }

  lib <- library_of(copy())
  expect_identical(installed_companion_lib(lib), lib)

  missing <- copy()
  rm(list = fns[[1L]], envir = missing)
  expect_identical(installed_companion_lib(library_of(missing)), NA_character_)

  # The E2 case: the same names, an older libfuzzer_engine().
  older <- copy()
  assign(
    "libfuzzer_engine",
    function(run_input, args, harness, wrapper) NULL,
    envir = older
  )
  expect_identical(installed_companion_lib(library_of(older)), NA_character_)

  edited <- copy()
  body(edited$shell_quote) <- quote(x)
  expect_identical(installed_companion_lib(library_of(edited)), NA_character_)

  expect_identical(
    installed_companion_lib(withr::local_tempdir()),
    NA_character_
  )

  # Under covr the bodies are covr's, so only names count.
  withr::local_envvar(R_COVR = "true")
  covered <- library_of(edited)
  expect_identical(installed_companion_lib(covered), covered)
  expect_identical(installed_companion_lib(library_of(missing)), NA_character_)
})

test_that("log_line() and campaign_result() read what a campaign left", {
  wd <- withr::local_tempdir()
  dir <- file.path(wd, ".zufuzz", "artifacts")
  dir.create(dir, recursive = TRUE)
  for (f in c(
    "crash-ab12",
    "crash-ab12.json",
    "timeout-00ff",
    "oom-1",
    "other",
    "fuzz-0.log"
  )) {
    writeLines("x", file.path(dir, f))
  }
  res <- campaign_result(77L, "a\nINFO: x 1\nINFO: x 2\n", wd)
  expect_identical(res$artifacts, c("crash-ab12", "oom-1", "timeout-00ff"))
  expect_identical(log_line(res$stderr, "^INFO: x"), "INFO: x 1")
  expect_identical(log_line(res$stderr, "^nothing"), NA_character_)
})

test_that("a campaign's UBSan reports go under its directory and are read back", {
  wd <- withr::local_tempdir()
  withr::local_envvar(
    UBSAN_OPTIONS = "print_stacktrace=1:log_path=/elsewhere/ubsan:x=1"
  )
  env <- harness_env(wd = wd)
  expect_identical(
    env[["UBSAN_OPTIONS"]],
    paste0(
      "print_stacktrace=1:log_path=",
      file.path(wd, ".ubsan", "ubsan"),
      ":x=1"
    )
  )
  # Without a directory, the job's own log_path stays.
  expect_identical(
    harness_env()[["UBSAN_OPTIONS"]],
    "print_stacktrace=1:log_path=/elsewhere/ubsan:x=1"
  )
  # libFuzzer's stack trace of an expected crash is no finding; a runtime
  # error is.
  writeLines(
    "    #0 0x1 in fuzzer::PrintStackTrace()",
    file.path(wd, ".ubsan", "ubsan.1")
  )
  expect_identical(campaign_result(77L, "", wd)$ubsan, character())
  writeLines(
    c("a.c:1:2: runtime error: load of null pointer", "    #0 0x1 in f"),
    file.path(wd, ".ubsan", "ubsan.2")
  )
  expect_identical(
    campaign_result(77L, "", wd)$ubsan,
    "a.c:1:2: runtime error: load of null pointer"
  )
})

test_that("startup_handlers() sees R's own handlers, and R_NO_SEGV_HANDLER", {
  skip_on_os("windows")
  # R always takes SIGINT, SIGUSR1 and SIGUSR2, and SIGSEGV, SIGILL and
  # SIGBUS unless R_NO_SEGV_HANDLER is set (R-admin, "Startup"). A
  # sanitizer runtime may add SIGSEGV and SIGBUS to the second.
  with <- strsplit(startup_handlers(FALSE), " ", fixed = TRUE)[[1L]]
  without <- strsplit(startup_handlers(TRUE), " ", fixed = TRUE)[[1L]]
  expect_identical(
    with,
    c("SIGSEGV", "SIGILL", "SIGBUS", "SIGINT", "SIGUSR1", "SIGUSR2")
  )
  expect_true(all(c("SIGINT", "SIGUSR1", "SIGUSR2") %in% without))
  expect_false("SIGILL" %in% without)
  expect_true(all(without %in% with))
})

test_that("Gate A's ASan preload is a sanitizer runtime in the child, and only there", {
  skip_without_installed_companion()
  env <- asan_preload()
  skip_if(is.null(env), asan_preload_why())
  # Without the preload the child has no sanitizer (or asan_preload() would
  # have declined); with it, ASan's entry points resolve.
  expect_false(child_sanitized())
  expect_true(child_sanitized(env))
  expect_true(startsWith(env[["LD_PRELOAD"]], "/"))
})

test_that("Gate A's ASan configuration is never silently absent where required", {
  withr::local_envvar(ZUFLF_GATE_A_PRELOAD = "required")
  if (is.na(asan_preload_why())) {
    expect_false(is.null(asan_preload()))
  } else {
    expect_error(asan_preload(), "ZUFLF_GATE_A_PRELOAD=required, but ")
  }
})
