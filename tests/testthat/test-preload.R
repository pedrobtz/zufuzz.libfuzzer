# Stage E3: the preload object and Configuration B (zufuzz design §10, "Two
# ways to get a sanitized R process" and "The symbol-resolution trap").
# The oracle for symbol order is libFuzzer's own `INFO: Loaded N modules (M
# inline 8-bit counters)` line in the child, never the bridge's summary of
# it; the bridge's line is checked against libFuzzer's.

intercepted <- c(
  "malloc",
  "free",
  "calloc",
  "realloc",
  "memcmp",
  "bcmp",
  "strcmp",
  "strncmp",
  "strcasecmp",
  "strncasecmp",
  "strstr",
  "strcasestr",
  "memmem"
)

test_that("preload_path() is libFuzzer, its glue, and nothing ASan intercepts", {
  skip_without_nm()
  path <- preload_path()
  expect_true(file.exists(path))
  expect_identical(path, normalizePath(path))
  expect_identical(basename(path), preload_file())
  syms <- defined_symbols(path)
  for (s in c(
    "LLVMFuzzerRunDriver",
    "__sanitizer_cov_8bit_counters_init",
    "__sanitizer_cov_pcs_init",
    "__sanitizer_cov_trace_cmp4",
    "__sanitizer_weak_hook_memcmp",
    "zufuzz_preload_info"
  )) {
    expect_identical(unname(syms[s]), "T", label = s)
  }
  # Preloaded ahead of ASan with its link-order check off, it must leave
  # every intercepted function to the runtime (design §10, 2026-12-10).
  expect_identical(intersect(intercepted, names(syms)), character())
  expect_false("main" %in% names(syms))
})

test_that("the preload uses nothing of R's", {
  skip_without_nm()
  path <- preload_path()
  darwin <- Sys.info()[["sysname"]] == "Darwin"
  # LD_PRELOAD reaches /bin/sh and every tool R's launcher runs, which have
  # no libR: one undefined R symbol and they would fail to start.
  undefined <- system2(
    Sys.which("nm"),
    c(
      if (darwin) "-gu" else "-D",
      "-P",
      if (!darwin) "--undefined-only",
      shQuote(path)
    ),
    stdout = TRUE
  )
  names <- sub(
    "^_",
    "",
    vapply(strsplit(trimws(undefined), " +"), `[[`, "", 1L)
  )
  expect_identical(grep("^(Rf_|R_|SET|SEXP)", names, value = TRUE), character())
  deps <- if (darwin) {
    system2("otool", c("-L", shQuote(path)), stdout = TRUE)[-1L]
  } else {
    grep(
      "NEEDED",
      system2("objdump", c("-p", shQuote(path)), stdout = TRUE),
      value = TRUE
    )
  }
  expect_true(length(deps) > 0L)
  expect_false(any(grepl("libR\\.", deps)))
})

test_that("preload_path() is an error of its class without the object", {
  local_mocked_bindings(preload_file = function(...) "zufuzz_preload.none")
  expect_error(preload_path(), class = "zufuzz_libfuzzer_no_preload")
  expect_error(preload_path(), class = "zufuzz_libfuzzer_error")
})

test_that("the preload is named for its platform", {
  expect_identical(preload_file("Darwin"), "zufuzz_preload.dylib")
  expect_identical(preload_file("Linux"), "zufuzz_preload.so")
})

test_that("with the preload, a target's counters reach libFuzzer", {
  skip_without_installed_companion()
  b <- config_b()
  # The input every run below starts from: the prefix and 16 bytes, which
  # overflow the target's 8 on the first execution.
  seed <- c(charToRaw("ZUFZ"), as.raw(0x41:0x50))
  res <- run_harness(
    "harness-preload.R",
    c("-seed=1", "-runs=100"),
    env = config_b_env(b),
    wd = campaign_dir(list(seed))
  )
  n <- loaded_line(res$stderr)
  # Two modules, the target's and R's, and more counters than R has sites.
  expect_identical(n[["modules"]], 2)
  expect_gt(n[["counters"]], n[["sites"]])
  expect_true(grepl(
    "INFO: zufuzz: libFuzzer from the preload ",
    res$stderr,
    fixed = TRUE
  ))
  expect_true(grepl(
    sprintf(
      "INFO: zufuzz: native counters: %d in 1 modules (R sites: %d)",
      n[["counters"]] - n[["sites"]],
      n[["sites"]]
    ),
    res$stderr,
    fixed = TRUE
  ))
  expect_false(grepl("WARNING: zufuzz: no native counters", res$stderr))

  # The defect, found on the seed and kept, as ASan reported it.
  expect_identical(res$artifacts, paste0("crash-", sha1_of(seed)))
  expect_true(grepl(
    "ERROR: AddressSanitizer: heap-buffer-overflow",
    res$stderr
  ))
  summary <- log_line(res$stderr, "^SUMMARY: AddressSanitizer: ")
  expect_false(is.na(summary))

  # Replay: the artifact alone, under the same configuration, reproduces
  # the same SUMMARY: line.
  crash <- file.path(res$artifact_dir, res$artifacts)
  again <- run_harness(
    "harness-preload.R",
    crash,
    env = config_b_env(b),
    wd = res$wd,
    corpus = FALSE
  )
  expect_false(identical(again$status, 0L))
  expect_identical(
    log_line(again$stderr, "^SUMMARY: AddressSanitizer: "),
    summary
  )
})

test_that("without the preload, ASan keeps the counters and the check says so", {
  skip_without_installed_companion()
  b <- config_b()
  res <- run_harness(
    "harness-preload.R",
    c("-seed=1", "-runs=20"),
    env = config_b_env(b, preload = NULL),
    wd = campaign_dir(list(charToRaw("harmless")))
  )
  expect_identical(res$status, 0L)
  n <- loaded_line(res$stderr)
  # The trap: the target's registration went to the runtime's weak no-op,
  # so libFuzzer has R's module alone.
  expect_identical(n[["modules"]], 1)
  expect_identical(n[["counters"]], n[["sites"]])
  expect_true(grepl(
    sprintf(
      "INFO: zufuzz: native counters: 0 in 0 modules (R sites: %d)",
      n[["sites"]]
    ),
    res$stderr,
    fixed = TRUE
  ))
  expect_true(grepl(
    paste0(
      "WARNING: zufuzz: no native counters appeared: a target's sancov ",
      "callbacks resolve to ",
      b$runtime
    ),
    res$stderr,
    fixed = TRUE
  ))
  expect_false(grepl("from the preload", res$stderr, fixed = TRUE))
})

test_that("with the preload and no instrumented target, the check says so", {
  skip_without_installed_companion()
  b <- config_b()
  res <- run_harness(
    "harness-preload.R",
    c("-seed=1", "-runs=20"),
    env = config_b_env(b, target = FALSE),
    wd = campaign_dir(list(charToRaw("harmless")))
  )
  # A clean exit: the package's own libFuzzer and the preload's keep their
  # globals apart (-Bsymbolic), where interposed they were destroyed twice.
  expect_identical(res$status, 0L)
  expect_false(grepl("AddressSanitizer", res$stderr, fixed = TRUE))
  n <- loaded_line(res$stderr)
  expect_identical(n[["modules"]], 1)
  expect_identical(n[["counters"]], n[["sites"]])
  expect_true(grepl(
    paste0(
      "WARNING: zufuzz: no native counters appeared: no target built with ",
      "-fsanitize=fuzzer-no-link was loaded before fuzz()"
    ),
    res$stderr,
    fixed = TRUE
  ))
})

# #23: the check is on exactly where libFuzzer's driver runs inputs itself,
# which tools/bridge/driver compares with libFuzzer's own ParseFlags(); these
# two show the bridge hands the driver's argv to that decision. Under E3's
# reading, any -workers or -fork made the process a parent and the check
# stayed off.
test_that("-workers without -jobs runs inputs here, so the check is on (#23)", {
  skip_without_installed_companion()
  b <- config_b()
  res <- run_harness(
    "harness-preload.R",
    c("-seed=1", "-runs=20", "-workers=2"),
    env = config_b_env(b, target = FALSE),
    wd = campaign_dir(list(charToRaw("harmless")))
  )
  expect_identical(res$status, 0L)
  n <- loaded_line(res$stderr)
  expect_true(grepl(
    sprintf(
      "INFO: zufuzz: native counters: 0 in 0 modules (R sites: %d)",
      n[["sites"]]
    ),
    res$stderr,
    fixed = TRUE
  ))
})

test_that("-fork given input files runs them here, so the check is on (#23)", {
  skip_without_installed_companion()
  b <- config_b()
  wd <- campaign_dir()
  writeBin(charToRaw("harmless"), file.path(wd, "input"))
  res <- run_harness(
    "harness-preload.R",
    c("-fork=1", "input"),
    env = config_b_env(b, target = FALSE),
    wd = wd,
    corpus = FALSE
  )
  expect_identical(res$status, 0L)
  expect_true(grepl("Running: input", res$stderr, fixed = TRUE))
  n <- loaded_line(res$stderr)
  expect_true(grepl(
    sprintf(
      "INFO: zufuzz: native counters: 0 in 0 modules (R sites: %d)",
      n[["sites"]]
    ),
    res$stderr,
    fixed = TRUE
  ))
})

test_that("in a plain R with no preload, the check stays off", {
  skip_without_installed_companion()
  skip_if(child_sanitized(), "R has a sanitizer runtime (a sanitizer job)")
  res <- run_harness(
    "harness-preload.R",
    c("-seed=1", "-runs=20"),
    wd = campaign_dir(list(charToRaw("harmless")))
  )
  expect_identical(res$status, 0L)
  expect_false(grepl("native counters", res$stderr, fixed = TRUE))
  expect_false(grepl("from the preload", res$stderr, fixed = TRUE))
})

test_that("in an R with a sanitizer runtime, the check names where the callbacks went", {
  skip_without_installed_companion()
  skip_if_not(
    child_sanitized(),
    "R has no sanitizer runtime (sanitizer jobs only)"
  )
  res <- run_harness(
    "harness-preload.R",
    c("-seed=1", "-runs=20"),
    wd = campaign_dir(list(charToRaw("harmless")))
  )
  expect_identical(res$status, 0L)
  n <- loaded_line(res$stderr)
  expect_true(grepl(
    sprintf(
      "INFO: zufuzz: native counters: 0 in 0 modules (R sites: %d)",
      n[["sites"]]
    ),
    res$stderr,
    fixed = TRUE
  ))
  expect_true(grepl(
    "WARNING: zufuzz: no native counters appeared",
    res$stderr,
    fixed = TRUE
  ))
  # Which of the three reasons (#25), by where the registration call is
  # defined, read with nm from R's executable, the objects in LD_PRELOAD
  # and the shared objects it needs, in the order the global scope searches
  # them: R's executable (clang's static ASan); a shared runtime, named by
  # its path (GCC's libasan, preloaded by the r-hub gcc-asan image, #28);
  # or neither, so it resolves to the driving libFuzzer itself (a
  # UBSan-only R, whose runtime defines no sancov callback).
  skip_without_nm()
  exe <- file.path(R.home("bin"), "exec", "R")
  definer <- sancov_definer(exe)
  reason <- log_line(res$stderr, "no native counters appeared")
  if (identical(definer, "exe")) {
    expect_match(reason, "R's executable \\S*/exec/R defines")
  } else if (!is.na(definer)) {
    expect_match(
      reason,
      paste0("sancov callbacks resolve to \\S*", basename(definer)),
      info = definer
    )
  } else {
    expect_match(reason, "no target built with -fsanitize=fuzzer-no-link")
  }
})

test_that("on macOS, what DYLD_INSERT_LIBRARIES does is recorded", {
  skip_without_installed_companion()
  skip_if_not(identical(Sys.info()[["sysname"]], "Darwin"), "macOS only")
  sip <- suppressWarnings(system2(
    "csrutil",
    "status",
    stdout = TRUE,
    stderr = TRUE
  ))
  sip_on <- any(grepl("status: enabled", sip, fixed = TRUE))
  res <- run_harness(
    "harness-preload.R",
    c("-seed=1", "-runs=5"),
    env = c(DYLD_INSERT_LIBRARIES = preload_path()),
    wd = campaign_dir(list(charToRaw("harmless")))
  )
  drove <- grepl(
    "INFO: zufuzz: libFuzzer from the preload",
    res$stderr,
    fixed = TRUE
  )
  # With SIP off, dyld inserts the object into /bin/sh as well (Rscript
  # starts R through it), an arm64e binary on Apple silicon that cannot
  # load an arm64 library, and dyld ends it.
  refused <- grepl(
    "terminating because inserted dylib",
    res$stderr,
    fixed = TRUE
  )
  outcome <- if (drove) {
    "drove the campaign"
  } else if (refused) {
    "was refused by dyld"
  } else {
    "did not reach R"
  }
  # The outcome is recorded (roadmap, E3), not worked around: on the log,
  # with SIP's state, for the roadmap to cite.
  message(
    "macOS: SIP '",
    paste(trimws(sip), collapse = " "),
    "'; the preload ",
    outcome
  )
  if (refused) {
    message(
      "macOS: dyld: ",
      grep("^dyld", strsplit(res$stderr, "\n")[[1L]], value = TRUE)[[1L]]
    )
  }
  expect_false(grepl("AddressSanitizer|double free", res$stderr))
  if (sip_on) {
    # Rscript starts R through /bin/sh, a protected program, and SIP
    # removes the variable on the way; the campaign runs to its budget.
    expect_false(drove)
    expect_false(refused)
    expect_identical(res$status, 0L)
  } else if (refused) {
    # Nothing ran: the variable is fatal to the shell, not to R.
    expect_true(grepl("need 'arm64e'", res$stderr, fixed = TRUE))
    expect_false(drove)
  } else {
    expect_identical(res$status, 0L)
  }
})
