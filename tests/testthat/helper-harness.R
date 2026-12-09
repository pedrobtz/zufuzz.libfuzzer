# Running harness fixtures in child processes.
#
# A campaign ends its process (design §3, "When fuzz() returns"), so every
# test that starts one runs it in a child, through processx, and reads what
# it left: the exit status, stderr, and the artifact directory. The child
# loads zufuzz and this package from the library, so the installed copy
# must be the code under test: under R CMD check it is; under
# devtools::test() these tests skip unless an installed copy is current.

fixture <- function(name) {
  normalizePath(testthat::test_path("fixtures", name), mustWork = TRUE)
}

sha1_of <- function(bytes) {
  digest::digest(bytes, algo = "sha1", serialize = FALSE)
}

# The library holding an installed copy of this package that has every R
# function the namespace under test has, or NA.
installed_companion_lib <- function(
  libs = .libPaths(),
  ns = asNamespace("zufuzz.libfuzzer")
) {
  for (lib in libs) {
    index <- file.path(lib, "zufuzz.libfuzzer", "R", "zufuzz.libfuzzer.rdx")
    if (!file.exists(index)) {
      next
    }
    installed <- names(readRDS(index)$variables)
    loaded <- Filter(
      function(nm) is.function(get(nm, envir = ns)),
      ls(ns, all.names = TRUE)
    )
    return(if (all(loaded %in% installed)) lib else NA_character_)
  }
  NA_character_
}

skip_without_installed_companion <- function() {
  testthat::skip_on_os("windows")
  if (is.na(installed_companion_lib())) {
    testthat::skip(paste(
      "zufuzz.libfuzzer is not installed, or the installed copy is older",
      "than the code under test; the campaign runs in a child process"
    ))
  }
}

# The gctorture step the test process runs under, 0 when it does not.
current_gctorture_step <- function() {
  step <- gctorture2(0)
  gctorture2(step)
  step
}

# The native fixture library (fixtures/native.c), compiled once per test
# process with R CMD SHLIB.
native_fixture_lib <- local({
  built <- NULL
  function() {
    if (!is.null(built) && file.exists(built)) {
      return(built)
    }
    dir <- tempfile("zflf-native-")
    dir.create(dir)
    file.copy(fixture("native.c"), dir)
    res <- processx::run(
      file.path(R.home("bin"), "R"),
      c("CMD", "SHLIB", "native.c"),
      wd = dir,
      error_on_status = FALSE
    )
    lib <- file.path(dir, paste0("native", .Platform$dynlib.ext))
    if (res$status != 0L || !file.exists(lib)) {
      stop("cannot build the native fixtures:\n", res$stdout, res$stderr)
    }
    built <<- lib
    lib
  }
})

# The environment of a child: this one's, less anything that would change
# what the campaign does, plus the test settings the fixtures read.
harness_env <- function(env = character(), torture = FALSE) {
  base <- Sys.getenv()
  drop <- c(
    "R_NO_SEGV_HANDLER",
    "ZUFUZZ_ARTIFACT_DIR",
    "ZUFUZZ_EXPECT_FINGERPRINT",
    "ZUFUZZ_NO_INSTRUMENT",
    "__AFL_SHM_ID"
  )
  out <- base[setdiff(names(base), drop)]
  out[["ZUFLF_TEST_LIBS"]] <- paste(.libPaths(), collapse = .Platform$path.sep)
  out[["ZUFLF_TEST_PRELUDE"]] <- fixture("prelude.R")
  step <- if (torture) current_gctorture_step() else 0L
  if (step > 0L) {
    out[["ZUFLF_TEST_GCTORTURE"]] <- as.character(step)
  }
  for (nm in names(env)) {
    out[[nm]] <- env[[nm]]
  }
  out
}

# A directory to run a campaign in, with a corpus of the given inputs.
campaign_dir <- function(seeds = list()) {
  wd <- tempfile("zflf-campaign-")
  dir.create(file.path(wd, "corpus"), recursive = TRUE)
  for (i in seq_along(seeds)) {
    writeBin(seeds[[i]], file.path(wd, "corpus", sprintf("seed-%d", i)))
  }
  normalizePath(wd)
}

# Runs `Rscript --vanilla <harness> corpus <args>` in `wd` and returns what
# it left. Artifacts go to .zufuzz/artifacts under `wd`, zufuzz's default.
run_harness <- function(
  harness,
  args = character(),
  env = character(),
  wd = campaign_dir(),
  corpus = TRUE,
  torture = FALSE,
  timeout = 300
) {
  res <- processx::run(
    file.path(R.home("bin"), "Rscript"),
    c("--vanilla", fixture(harness), if (corpus) "corpus", args),
    env = harness_env(env, torture = torture),
    wd = wd,
    error_on_status = FALSE,
    timeout = timeout,
    cleanup_tree = TRUE
  )
  campaign_result(res$status, res$stderr, wd)
}

campaign_result <- function(status, stderr, wd) {
  dir <- file.path(wd, ".zufuzz", "artifacts")
  list(
    status = status,
    stderr = stderr,
    wd = wd,
    artifact_dir = dir,
    artifacts = sort(list.files(
      dir,
      pattern = "^(crash|timeout|oom)-[0-9a-f]+$"
    ))
  )
}

# The first line of `text` matching `pattern`, or NA.
log_line <- function(text, pattern) {
  lines <- strsplit(text, "\n", fixed = TRUE)[[1L]]
  hit <- grep(pattern, lines, value = TRUE)
  if (length(hit)) hit[[1L]] else NA_character_
}

# Calls zflf_run_driver once per entry of `calls`, each the argument list
# as R source with `f` a function of one argument, in a child process, and
# returns one line per call: "value: <result>" or "error: <message>".
run_driver_calls <- function(calls) {
  code <- c(
    "source(Sys.getenv('ZUFLF_TEST_PRELUDE'))",
    "run <- zufuzz.libfuzzer:::native('zflf_run_driver')",
    "f <- function(bytes) FALSE",
    sprintf(
      paste0(
        "tryCatch(cat('value:', .Call(run, %s), '\\n', file = '@out@', ",
        "append = TRUE), error = function(e) cat('error:', ",
        "conditionMessage(e), '\\n', file = '@out@', append = TRUE))"
      ),
      calls
    )
  )
  out <- tempfile("zflf-calls-")
  code <- gsub("@out@", out, code, fixed = TRUE)
  res <- processx::run(
    file.path(R.home("bin"), "Rscript"),
    c("--vanilla", "-e", paste(code, collapse = "\n")),
    env = harness_env(),
    error_on_status = FALSE,
    timeout = 120
  )
  lines <- if (file.exists(out)) trimws(readLines(out, warn = FALSE))
  list(status = res$status, lines = lines, stderr = res$stderr)
}
