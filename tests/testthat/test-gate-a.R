# Gate A: the bridge is viable in R on every platform the companion
# supports (roadmap, Gate A; zufuzz design §4 "Signals" and §16 items 1, 3,
# 5 and 6). Every E1-E2 fixture is run again, here, and reduced to an
# outcome: exit status, artifacts, sidecars and the lines libFuzzer and
# zufuzz print. The oracle is `plain_linux`, below: each fixture's outcome
# on Ubuntu with GCC and a stock R, which this file checks on every plain
# Linux leg. The macOS legs (Apple clang) and Linux with an ASan runtime in
# LD_PRELOAD must give the same outcome, case for case. tools/ci/platform.sh
# runs this file on both platforms (platforms.yaml), and requires the ASan
# half on Ubuntu.

# What every case gave on plain Linux. A difference on another platform is
# a failure of the signal or unwind strategy there, which the roadmap says
# drops the platform rather than documents it. The one platform difference
# libFuzzer itself makes, -fork's exit status (design decisions, "the exit
# status is the last job's"), is reduced to whether the status is the one
# libFuzzer's "INFO: exiting:" line names.
zf_crash <- paste0("crash-", sha1_of(zf))
plain_linux <- list(
  "escaped R error" = c(
    status = "77",
    artifacts = zf_crash,
    sidecars = zf_crash,
    lines = "ERROR: libFuzzer: deadly signal; ==zufuzz== Uncaught R error; magic prefix reached"
  ),
  "R error outside the target" = c(
    status = "77",
    artifacts = paste0("crash-", sha1_of(raw(0))),
    sidecars = "",
    lines = "==zufuzz== Uncaught R error; raised outside the target"
  ),
  "restart out of the target" = c(
    status = "77",
    artifacts = zf_crash,
    sidecars = "",
    lines = "ERROR: libFuzzer: deadly signal; R unwound out of the fuzz target"
  ),
  "quit() in the target" = c(
    status = "77",
    artifacts = zf_crash,
    sidecars = "",
    lines = "ERROR: libFuzzer: fuzz target exited"
  ),
  "unguided baseline" = c(
    status = "0",
    artifacts = "",
    sidecars = "",
    lines = "no interesting inputs were found so far; Done 100 runs"
  ),
  "instrumented target" = c(
    status = "0",
    artifacts = "",
    sidecars = "",
    lines = "one module of one counter a site"
  ),
  "repeat hang under -timeout" = c(
    status = "70",
    artifacts = paste0("timeout-", sha1_of(zf)),
    sidecars = "",
    lines = "ERROR: libFuzzer: timeout"
  ),
  "busy C hang under -timeout" = c(
    status = "70",
    artifacts = paste0("timeout-", sha1_of(zf)),
    sidecars = "",
    lines = "ERROR: libFuzzer: timeout"
  ),
  "SIGINT" = c(
    status = "72",
    artifacts = "",
    sidecars = "",
    lines = "libFuzzer: run interrupted; exiting"
  ),
  "gate: the expected error after another" = c(
    status = "77",
    artifacts = paste0("crash-", sha1_of(charToRaw("zb"))),
    sidecars = paste0("crash-", sha1_of(charToRaw("zb"))),
    lines = "fingerprint as run-once's; one diagnostic"
  ),
  "gate: no input matches" = c(
    status = "0",
    artifacts = "",
    sidecars = "",
    lines = "fuzzing was not performed"
  ),
  "per-input controls" = c(
    status = "0",
    artifacts = "",
    sidecars = "",
    lines = "log as run-once's"
  ),
  "coverage_out on a finding" = c(
    status = "nonzero",
    artifacts = zf_crash,
    sidecars = zf_crash,
    lines = "report as run-once's"
  ),
  "-fork=1 -ignore_crashes=1" = c(
    status = "as libFuzzer's exiting line",
    artifacts = "3 or more crashes, each zf-prefixed and named by its SHA-1",
    sidecars = "every crash",
    lines = "INFO: -fork=1: fuzzing in separate process(s); jobs are the wrapper"
  ),
  "-jobs=2" = c(
    status = "0",
    artifacts = "",
    sidecars = "",
    lines = "both jobs: exit code 0, Done 10 runs, handlers as at startup without R's"
  ),
  "-minimize_crash=1" = c(
    status = "0",
    artifacts = "zf",
    sidecars = "",
    lines = "CRASH_MIN: executing the wrapper; CRASH_MIN: failed to minimize beyond"
  ),
  "minimize() under the gate" = c(
    status = "",
    artifacts = "6 bytes",
    sidecars = "",
    lines = "fingerprint kept; libFuzzer's steps returned from the other error"
  )
)
for (signal in c("null", "ill", "bus")) {
  for (handler in c("with", "without")) {
    plain_linux[[sprintf(
      "native %s crash %s R's handler",
      signal,
      handler
    )]] <- c(
      status = "77",
      artifacts = zf_crash,
      sidecars = "",
      lines = "ERROR: libFuzzer: deadly signal; reset all six; handlers as at startup"
    )
  }
}

# The lines of `markers` found in `stderr`, in order, as one string.
found <- function(stderr, markers) {
  paste(
    markers[vapply(markers, grepl, logical(1), stderr, fixed = TRUE)],
    collapse = "; "
  )
}

outcome <- function(res, lines) {
  json <- list.files(res$artifact_dir, pattern = "\\.json$")
  c(
    status = as.character(res$status),
    artifacts = paste(res$artifacts, collapse = " "),
    sidecars = paste(sort(sub("\\.json$", "", json)), collapse = " "),
    lines = lines
  )
}

# The run-once oracles, computed once per test process, without any
# preload: what a configuration's campaign must agree with.
oracle <- local({
  cache <- list()
  function(name, compute) {
    if (is.null(cache[[name]])) {
      cache[[name]] <<- compute()
    }
    cache[[name]]
  }
})

run_once_log <- function(env, engine, inputs) {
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
    env = c(env, ZUFLF_TEST_ENGINE = engine, ZUFLF_TEST_LOG = log),
    wd = wd,
    corpus = FALSE
  )
  list(status = res$status, log = if (file.exists(log)) readLines(log))
}

coverage_of <- function(env, engine, inputs) {
  wd <- campaign_dir()
  out <- file.path(wd, "coverage.json")
  res <- run_harness(
    "harness-coverage.R",
    input_files(wd, inputs),
    env = c(env, ZUFLF_TEST_ENGINE = engine, ZUFLF_TEST_COVERAGE = out),
    wd = wd,
    corpus = FALSE
  )
  res$report <- if (file.exists(out)) {
    jsonlite::read_json(out, simplifyVector = TRUE)
  }
  res
}

native_case <- function(signal, no_segv) {
  force(signal)
  force(no_segv)
  function(env) {
    env <- c(
      env,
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
      wd = campaign_dir(list(zf))
    )
    # The bridge's report against a fresh R's handlers in the same
    # configuration: a preloaded ASan adds its own SIGSEGV and SIGBUS.
    startup <- startup_handlers(
      no_segv,
      env[setdiff(names(env), "R_NO_SEGV_HANDLER")]
    )
    reset <- sprintf(
      "INFO: zufuzz: reset to SIG_DFL: %s; had a handler: %s\n",
      all_six,
      startup
    )
    lines <- c(
      found(res$stderr, "ERROR: libFuzzer: deadly signal"),
      if (
        grepl(
          sprintf("reset to SIG_DFL: %s;", all_six),
          res$stderr,
          fixed = TRUE
        )
      ) {
        "reset all six"
      },
      if (grepl(reset, res$stderr, fixed = TRUE)) "handlers as at startup"
    )
    outcome(res, paste(lines[nzchar(lines)], collapse = "; "))
  }
}

hang_case <- function(how) {
  force(how)
  function(env) {
    res <- run_harness(
      "harness-hang.R",
      c("-timeout=2", "-runs=100"),
      env = c(
        env,
        ZUFLF_TEST_HANG = how,
        ZUFLF_TEST_NATIVE_LIB = native_fixture_lib()
      ),
      wd = campaign_dir(list(zf))
    )
    outcome(res, found(res$stderr, "ERROR: libFuzzer: timeout"))
  }
}

escape_case <- function(how, seeds, markers) {
  function(env) {
    res <- run_harness(
      "harness-escape.R",
      "-runs=100",
      env = c(env, ZUFLF_TEST_ESCAPE = how),
      wd = campaign_dir(seeds)
    )
    outcome(res, found(res$stderr, markers))
  }
}

gate_a_cases <- list(
  "escaped R error" = function(env) {
    res <- run_harness(
      "harness-error.R",
      "-runs=100",
      env = env,
      wd = campaign_dir(list(zf))
    )
    outcome(
      res,
      found(
        res$stderr,
        c(
          "ERROR: libFuzzer: deadly signal",
          "==zufuzz== Uncaught R error",
          "magic prefix reached"
        )
      )
    )
  },
  "R error outside the target" = escape_case(
    "before_each",
    list(),
    c("==zufuzz== Uncaught R error", "raised outside the target")
  ),
  "restart out of the target" = escape_case(
    "restart",
    list(zf),
    c("ERROR: libFuzzer: deadly signal", "R unwound out of the fuzz target")
  ),
  "quit() in the target" = escape_case(
    "quit",
    list(zf),
    c("ERROR: libFuzzer: fuzz target exited", "==zufuzz== Uncaught R error")
  ),
  "unguided baseline" = function(env) {
    res <- run_harness("harness-pass.R", "-runs=100", env = env)
    outcome(
      res,
      found(
        res$stderr,
        c(
          "no interesting inputs were found so far",
          "Done 100 runs",
          "inline 8-bit counters"
        )
      )
    )
  },
  "instrumented target" = function(env) {
    res <- run_harness(
      "harness-instrumented.R",
      c("-runs=100", "-seed=1"),
      env = env
    )
    sites <- sub(
      ".*sites ",
      "",
      log_line(res$stderr, "^zufuzz fixture: sites [0-9]+$")
    )
    module <- sprintf(
      "INFO: Loaded 1 modules   (%s inline 8-bit counters)",
      sites
    )
    outcome(
      res,
      if (grepl(module, res$stderr, fixed = TRUE)) {
        "one module of one counter a site"
      } else {
        paste("no module line for", sites, "sites")
      }
    )
  },
  "repeat hang under -timeout" = hang_case("repeat"),
  "busy C hang under -timeout" = hang_case("busy"),
  "SIGINT" = function(env) {
    wd <- campaign_dir()
    err <- file.path(wd, "stderr.log")
    p <- processx::process$new(
      file.path(R.home("bin"), "Rscript"),
      c(
        "--vanilla",
        fixture("harness-pass.R"),
        "corpus",
        "-max_total_time=120"
      ),
      env = harness_env(env, wd = wd),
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
    p$interrupt()
    p$wait(60000)
    log <- paste(readLines(err, warn = FALSE), collapse = "\n")
    res <- campaign_result(p$get_exit_status(), log, wd)
    outcome(res, found(log, "libFuzzer: run interrupted; exiting"))
  },
  "gate: the expected error after another" = function(env) {
    fp <- oracle("zb", function() {
      run_once_fingerprint("harness-gate.R", charToRaw("zb"))
    })
    wd <- campaign_dir()
    files <- input_files(wd, list(charToRaw("za"), charToRaw("zb")))
    res <- run_harness(
      "harness-gate.R",
      files,
      env = c(env, ZUFUZZ_EXPECT_FINGERPRINT = fp),
      wd = wd,
      corpus = FALSE
    )
    name <- paste0("crash-", sha1_of(charToRaw("zb")))
    same_fp <- file.exists(file.path(
      res$artifact_dir,
      paste0(name, ".json")
    )) &&
      identical(sidecar_of(res, name)$fingerprint, fp)
    diagnostics <- lengths(regmatches(
      res$stderr,
      gregexpr("==zufuzz== Uncaught R error", res$stderr, fixed = TRUE)
    ))
    outcome(
      res,
      paste(
        c(
          if (same_fp) "fingerprint as run-once's",
          if (diagnostics == 1L) "one diagnostic"
        ),
        collapse = "; "
      )
    )
  },
  "gate: no input matches" = function(env) {
    wd <- campaign_dir()
    res <- run_harness(
      "harness-gate.R",
      input_files(wd, list(charToRaw("za"), charToRaw("zb"), charToRaw("ok"))),
      env = c(env, ZUFUZZ_EXPECT_FINGERPRINT = strrep("0", 40)),
      wd = wd,
      corpus = FALSE
    )
    outcome(
      res,
      found(
        res$stderr,
        c("==zufuzz== Uncaught R error", "fuzzing was not performed")
      )
    )
  },
  "per-input controls" = function(env) {
    inputs <- list(charToRaw("a"), charToRaw("b"), charToRaw("a"))
    expected <- oracle("controls", function() {
      run_once_log(character(), "none", inputs)$log
    })
    got <- run_once_log(env, "libfuzzer", inputs)
    c(
      status = as.character(got$status),
      artifacts = "",
      sidecars = "",
      lines = if (length(expected) == 3L && identical(got$log, expected)) {
        "log as run-once's"
      } else {
        paste(got$log, collapse = " | ")
      }
    )
  },
  "coverage_out on a finding" = function(env) {
    inputs <- list(charToRaw("a"), charToRaw("zz"), zf)
    expected <- oracle("coverage", function() {
      coverage_of(character(), "none", inputs)$report
    })
    res <- coverage_of(env, "libfuzzer", inputs)
    out <- outcome(
      res,
      if (!is.null(expected) && identical(res$report, expected)) {
        "report as run-once's"
      } else {
        "report differs from run-once's"
      }
    )
    # The abort's status is libFuzzer's in individual-files mode, which
    # E2's test does not pin; that it is not a clean exit is the outcome.
    out[["status"]] <- if (identical(res$status, 0L)) "0" else "nonzero"
    out
  },
  "-fork=1 -ignore_crashes=1" = function(env) {
    wd <- campaign_dir(list(charToRaw(strrep("a", 64L))))
    res <- run_harness(
      "harness-error.R",
      c(
        "-fork=1",
        "-ignore_crashes=1",
        "-runs=2000",
        paste0("-dict=", fixture("zf.dict")),
        "-verbosity=2"
      ),
      env = env,
      wd = wd
    )
    said <- as.integer(sub(
      "^INFO: exiting: (-?[0-9]+) .*",
      "\\1",
      log_line(res$stderr, "^INFO: exiting: ")
    ))
    crashes <- grep("^crash-", res$artifacts, value = TRUE)
    well_formed <- vapply(
      crashes,
      function(name) {
        bytes <- readBin(file.path(res$artifact_dir, name), "raw", 1e5)
        identical(bytes[1:2], charToRaw("zf")) &&
          identical(name, paste0("crash-", sha1_of(bytes)))
      },
      logical(1)
    )
    sidecars <- file.exists(file.path(
      res$artifact_dir,
      paste0(crashes, ".json")
    ))
    wrapper <- expected_wrapper(wd, "harness-error.R")
    c(
      status = if (!is.na(said) && identical(res$status, bitwAnd(said, 255L))) {
        "as libFuzzer's exiting line"
      } else {
        paste(res$status, "against", said)
      },
      artifacts = if (length(crashes) >= 3L && all(well_formed)) {
        "3 or more crashes, each zf-prefixed and named by its SHA-1"
      } else {
        paste(length(crashes), "crashes,", sum(!well_formed), "malformed")
      },
      sidecars = if (all(sidecars)) {
        "every crash"
      } else {
        paste(sum(!sidecars), "missing")
      },
      lines = paste(
        c(
          found(res$stderr, "INFO: -fork=1: fuzzing in separate process(s)"),
          if (
            grepl(paste0("Created: ", wrapper, " "), res$stderr, fixed = TRUE)
          ) {
            "jobs are the wrapper"
          }
        ),
        collapse = "; "
      )
    )
  },
  "-jobs=2" = function(env) {
    wd <- campaign_dir()
    res <- run_harness(
      "harness-pass.R",
      c("-jobs=2", "-runs=10"),
      env = env,
      wd = wd
    )
    startup <- startup_handlers(TRUE, env)
    ok <- vapply(
      0:1,
      function(job) {
        path <- file.path(wd, sprintf("fuzz-%d.log", job))
        log <- if (file.exists(path)) {
          paste(readLines(path), collapse = "\n")
        } else {
          ""
        }
        grepl(
          sprintf("Job %d exited with exit code 0", job),
          res$stderr,
          fixed = TRUE
        ) &&
          grepl("Done 10 runs", log, fixed = TRUE) &&
          grepl(sprintf("had a handler: %s\n", startup), log, fixed = TRUE)
      },
      logical(1)
    )
    outcome(
      res,
      if (all(ok)) {
        "both jobs: exit code 0, Done 10 runs, handlers as at startup without R's"
      } else {
        paste("jobs ok:", paste(ok, collapse = " "))
      }
    )
  },
  "-minimize_crash=1" = function(env) {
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
      env = env,
      wd = wd,
      corpus = FALSE
    )
    wrapper <- expected_wrapper(wd, "harness-error.R")
    c(
      status = as.character(res$status),
      artifacts = if (file.exists(out)) {
        rawToChar(readBin(out, "raw", 64L))
      } else {
        ""
      },
      sidecars = "",
      lines = paste(
        c(
          if (
            grepl(
              paste0("CRASH_MIN: executing: ", wrapper, " "),
              res$stderr,
              fixed = TRUE
            )
          ) {
            "CRASH_MIN: executing the wrapper"
          },
          found(res$stderr, "CRASH_MIN: failed to minimize beyond")
        ),
        collapse = "; "
      )
    )
  },
  "minimize() under the gate" = function(env) {
    wd <- campaign_dir()
    log <- file.path(wd, "targets.log")
    finding <- file.path(wd, "crash-long")
    writeBin(charToRaw("aaaaaaaaaaaa"), finding)
    child <- harness_env(c(env, ZUFLF_TEST_LOG = log), wd = wd)
    keep <- intersect(
      c(
        "ZUFLF_TEST_LOG",
        "ZUFLF_TEST_LIBS",
        "ZUFLF_TEST_PRELUDE",
        "UBSAN_OPTIONS",
        names(env)
      ),
      names(child)
    )
    harness <- fixture("harness-shrink.R")
    withr::local_envvar(as.list(child[keep]))
    withr::local_dir(wd)
    first <- zufuzz::replay(harness, finding, timeout = 120)
    jsonlite::write_json(
      list(fingerprint = first$fingerprint, kind = "crash"),
      paste0(finding, ".json"),
      auto_unbox = TRUE
    )
    unlink(log)
    result <- zufuzz::minimize(harness, finding, runs = 200, timeout = 120)
    calls <- utils::read.table(log, col.names = c("pid", "step", "length"))
    steps <- calls[calls$step == 1L, ]
    short <- steps$length >= 2L & steps$length <= 5L
    went_on <- any(vapply(
      split(short, steps$pid),
      function(s) any(s[-length(s)]),
      logical(1)
    ))
    c(
      status = "",
      artifacts = paste(length(readBin(result$minimized, "raw", 64L)), "bytes"),
      sidecars = "",
      lines = paste(
        c(
          if (identical(result$stats$fingerprint, first$fingerprint)) {
            "fingerprint kept"
          },
          if (went_on) "libFuzzer's steps returned from the other error"
        ),
        collapse = "; "
      )
    )
  }
)
for (signal in c("null", "ill", "bus")) {
  for (no_segv in c(FALSE, TRUE)) {
    gate_a_cases[[sprintf(
      "native %s crash %s R's handler",
      signal,
      if (no_segv) "without" else "with"
    )]] <- native_case(signal, no_segv)
  }
}

test_that("every E1-E2 fixture has a plain-Linux outcome, and only those", {
  expect_setequal(names(gate_a_cases), names(plain_linux))
})

platform <- switch(
  Sys.info()[["sysname"]],
  Linux = "Linux",
  Darwin = "macOS",
  Sys.info()[["sysname"]]
)

for (config in c("plain", "ASan preloaded")) {
  for (case in names(gate_a_cases)) {
    test_that(sprintf("Gate A (%s, %s): %s", platform, config, case), {
      skip_if(
        current_gctorture_step() > 0L,
        "Gate A compares platforms, not GC safety; R-CMD-check and platforms run it"
      )
      skip_without_installed_companion()
      env <- if (identical(config, "plain")) {
        character()
      } else {
        asan_preload()
      }
      if (is.null(env)) {
        skip(asan_preload_why())
      }
      expect_identical(gate_a_cases[[case]](env), plain_linux[[case]])
    })
  }
}

test_that("Gate A (ASan preloaded): each input runs once, and twice only with -detect_leaks=1", {
  skip_if(
    current_gctorture_step() > 0L,
    "Gate A compares platforms, not GC safety; R-CMD-check and platforms run it"
  )
  skip_without_installed_companion()
  env <- asan_preload()
  skip_if(is.null(env), asan_preload_why())
  ran <- function(flags) {
    wd <- campaign_dir()
    log <- file.path(wd, "inputs.log")
    res <- run_harness(
      "harness-keep.R",
      c(input_files(wd, lapply(c("a", "b", "c"), charToRaw)), flags),
      env = c(env, ZUFLF_TEST_LOG = log),
      wd = wd,
      corpus = FALSE
    )
    expect_identical(res$status, 0L)
    readLines(log)
  }
  # Every input keeps 1 MB, so it ends with more mallocs than frees unless
  # a collection during it freed more (seen once, for the first input, on
  # rcnst). By default (the companion's leading -detect_leaks=0) each runs
  # once; a harness's own -detect_leaks=1, later in argv, wins and brings
  # back libFuzzer's second run of an input, never a third (#20).
  expect_identical(ran(character()), c("a", "b", "c"))
  twice <- rle(ran("-detect_leaks=1"))
  expect_identical(twice$values, c("a", "b", "c"))
  expect_true(all(twice$lengths %in% 1:2))
  expect_gt(sum(twice$lengths), 3L)
})
