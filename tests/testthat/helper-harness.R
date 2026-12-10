# Running harness fixtures in child processes.
#
# A campaign ends its process (design §3, "When fuzz() returns"), so every
# test that starts one runs it in a child, through processx, and reads what
# it left: the exit status, stderr, and the artifact directory. The child
# loads zufuzz and this package from the library, so the installed copy
# must be the code under test: under R CMD check it is; under
# devtools::test() these tests skip unless an installed copy is current.

# The input every fixture fails on, and the signals the bridge resets, in
# its order. Here rather than at the top of a test file, so that
# devtools::test(shuffle = TRUE) cannot run a test before them.
zf <- charToRaw("zf")
all_six <- "SIGSEGV SIGILL SIGBUS SIGINT SIGUSR1 SIGUSR2"

# Where zufuzz names the re-exec wrapper of `harness` run in `wd`.
expected_wrapper <- function(wd, harness) {
  file.path(
    wd,
    ".zufuzz",
    "bin",
    paste0(sha1_of(charToRaw(enc2utf8(fixture(harness)))), ".sh")
  )
}

fixture <- function(name) {
  normalizePath(testthat::test_path("fixtures", name), mustWork = TRUE)
}

sha1_of <- function(bytes) {
  digest::digest(bytes, algo = "sha1", serialize = FALSE)
}

# The library holding an installed copy of this package whose R functions
# are those of the namespace under test, the same names with the same
# formals and bodies, or NA. Names alone are not enough: Stage E2 changed
# libfuzzer_engine()'s arguments and the bridge's arity, and a stale copy
# with the same names (one a cached CI library kept) ran the old bridge.
installed_companion_lib <- function(
  libs = .libPaths(),
  ns = asNamespace("zufuzz.libfuzzer")
) {
  # Under covr (R_COVR=true) the namespace's bodies carry covr's counters
  # and the installed ones do not; that copy is covr's own install of the
  # source under test, so names are compared there.
  covr <- identical(Sys.getenv("R_COVR"), "true")
  same <- function(a, b) {
    covr ||
      (identical(deparse(formals(a)), deparse(formals(b))) &&
        identical(deparse(body(a)), deparse(body(b))))
  }
  for (lib in libs) {
    filebase <- file.path(lib, "zufuzz.libfuzzer", "R", "zufuzz.libfuzzer")
    if (!file.exists(paste0(filebase, ".rdx"))) {
      next
    }
    installed <- new.env()
    lazyLoad(filebase, envir = installed)
    loaded <- Filter(
      function(nm) is.function(get(nm, envir = ns)),
      ls(ns, all.names = TRUE)
    )
    current <- all(vapply(
      loaded,
      function(nm) {
        exists(nm, envir = installed, inherits = FALSE) &&
          same(get(nm, envir = installed), get(nm, envir = ns))
      },
      logical(1)
    ))
    return(if (current) lib else NA_character_)
  }
  NA_character_
}

# The library the children load this package from: with
# ZUFLF_TEST_INSTALL=true, one built from the source tree into a temporary
# library once per test process, whatever is installed; otherwise a current
# installed copy. The first is for CI jobs that test the source tree without
# installing it (gctorture.yml's testthat::test_local()), where every
# campaign test would otherwise skip, or run against whatever copy the
# job's cached library holds.
companion_lib <- local({
  built <- NULL
  function() {
    if (!is.null(built)) {
      return(built)
    }
    if (!identical(Sys.getenv("ZUFLF_TEST_INSTALL"), "true")) {
      return(installed_companion_lib())
    }
    src <- normalizePath(testthat::test_path("..", ".."), mustWork = TRUE)
    if (!file.exists(file.path(src, "DESCRIPTION"))) {
      return(NA_character_)
    }
    lib <- tempfile("zflf-lib-")
    dir.create(lib)
    res <- processx::run(
      file.path(R.home("bin"), "R"),
      c("CMD", "INSTALL", "--no-test-load", "-l", lib, src),
      error_on_status = FALSE,
      timeout = 1800
    )
    if (res$status != 0L) {
      stop("cannot install zufuzz.libfuzzer for the tests:\n", res$stderr)
    }
    built <<- lib
    lib
  }
})

skip_without_installed_companion <- function() {
  if (is.na(companion_lib())) {
    testthat::skip(paste(
      "zufuzz.libfuzzer is not installed, or the installed copy is older",
      "than the code under test; the campaign runs in a child process.",
      "R CMD INSTALL . first, or set ZUFLF_TEST_INSTALL=true"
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

# The signals among the six the bridge resets that a fresh R has a handler
# for, with or without R_NO_SEGV_HANDLER at startup, as one string in the
# bridge's order ("none" when there are none): R's own, and any a sanitizer
# runtime installed (ASan and UBSan take SIGSEGV and SIGBUS). Read with
# sigaction() by the native fixture in a child of its own, apart from the
# bridge, so it is the oracle for the bridge's "had a handler" report.
# `env` is added to the child's environment (Gate A's LD_PRELOAD).
startup_handlers <- local({
  cache <- list()
  function(no_segv, env = character()) {
    key <- paste(
      if (no_segv) "without" else "with",
      paste(names(env), env, sep = "=", collapse = "\n")
    )
    if (!is.null(cache[[key]])) {
      return(cache[[key]])
    }
    env <- harness_env(env)
    if (no_segv) {
      env[["R_NO_SEGV_HANDLER"]] <- "1"
    }
    code <- sprintf(
      "dyn.load(%s); cat(.Call('zflf_fx_handlers'), sep = ' ')",
      deparse(native_fixture_lib())
    )
    res <- processx::run(
      file.path(R.home("bin"), "Rscript"),
      c("--vanilla", "-e", code),
      env = env,
      timeout = 120
    )
    out <- trimws(res$stdout)
    if (!nzchar(out)) {
      out <- "none"
    }
    cache[[key]] <<- out
    out
  }
})

# The environment of a child: this one's, less anything that would change
# what the campaign does, plus the test settings the fixtures read.
#
# With `wd`, a UBSAN_OPTIONS log_path (the sanitizer jobs set one) moves
# under `wd`/.ubsan: libFuzzer prints the stack of every crash and timeout
# through the sanitizer runtime when there is one, so the fixtures' expected
# findings would land beside real reports. campaign_result() reads the
# reports back, and run_harness() fails on any "runtime error:" in them.
harness_env <- function(env = character(), torture = FALSE, wd = NULL) {
  base <- Sys.getenv()
  drop <- c(
    "R_NO_SEGV_HANDLER",
    "ZUFUZZ_ARTIFACT_DIR",
    "ZUFUZZ_EXPECT_FINGERPRINT",
    "ZUFUZZ_NO_INSTRUMENT",
    "__AFL_SHM_ID"
  )
  out <- base[setdiff(names(base), drop)]
  lib <- companion_lib()
  out[["ZUFLF_TEST_LIBS"]] <- paste(
    unique(c(if (!is.na(lib)) lib, .libPaths())),
    collapse = .Platform$path.sep
  )
  out[["ZUFLF_TEST_PRELUDE"]] <- fixture("prelude.R")
  step <- if (torture) current_gctorture_step() else 0L
  if (step > 0L) {
    out[["ZUFLF_TEST_GCTORTURE"]] <- as.character(step)
  }
  ubsan <- if ("UBSAN_OPTIONS" %in% names(out)) out[["UBSAN_OPTIONS"]]
  if (!is.null(wd) && !is.null(ubsan) && grepl("log_path=", ubsan)) {
    dir.create(file.path(wd, ".ubsan"), showWarnings = FALSE)
    opts <- strsplit(ubsan, ":", fixed = TRUE)[[1L]]
    opts[startsWith(opts, "log_path=")] <- paste0(
      "log_path=",
      file.path(wd, ".ubsan", "ubsan")
    )
    out[["UBSAN_OPTIONS"]] <- paste(opts, collapse = ":")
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
    env = harness_env(env, torture = torture, wd = wd),
    wd = wd,
    error_on_status = FALSE,
    timeout = timeout,
    cleanup_tree = TRUE
  )
  out <- campaign_result(res$status, res$stderr, wd)
  testthat::expect_identical(out$ubsan, character(), label = "UBSan reports")
  out
}

campaign_result <- function(status, stderr, wd) {
  dir <- file.path(wd, ".zufuzz", "artifacts")
  reports <- list.files(file.path(wd, ".ubsan"), full.names = TRUE)
  ubsan <- unlist(lapply(reports, function(f) {
    grep("runtime error:", readLines(f, warn = FALSE), value = TRUE)
  }))
  list(
    ubsan = as.character(ubsan),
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

# Writes each of `inputs` (raw vectors) to `wd` as in-1, in-2, ... and
# returns their names, for libFuzzer's individual-files mode (and run-once),
# which runs exactly those inputs, in that order, once each.
input_files <- function(wd, inputs) {
  names <- sprintf("in-%d", seq_along(inputs))
  for (i in seq_along(inputs)) {
    writeBin(inputs[[i]], file.path(wd, names[[i]]))
  }
  names
}

# The sidecar of the artifact named `name` in a campaign's artifact
# directory.
sidecar_of <- function(res, name) {
  jsonlite::read_json(
    file.path(res$artifact_dir, paste0(name, ".json")),
    simplifyVector = TRUE
  )
}

# The fingerprint run-once gives `input` under `harness` (engine "none"),
# from the sidecar it writes: the oracle for the companion's.
run_once_fingerprint <- function(harness, input) {
  wd <- campaign_dir()
  res <- run_harness(
    harness,
    input_files(wd, list(input)),
    env = c(ZUFLF_TEST_ENGINE = "none"),
    wd = wd,
    corpus = FALSE
  )
  testthat::expect_identical(res$status, 0L)
  name <- paste0("crash-", sha1_of(input))
  testthat::expect_identical(res$artifacts, name)
  sidecar_of(res, name)$fingerprint
}

# Whether a fresh R in `env` has a sanitizer runtime (the native fixture's
# dlsym() of ASan's, UBSan's, TSan's and MSan's entry points).
child_sanitized <- function(env = character()) {
  code <- sprintf(
    "dyn.load(%s); cat(.Call('zflf_fx_sanitized'))",
    deparse(native_fixture_lib())
  )
  res <- processx::run(
    file.path(R.home("bin"), "Rscript"),
    c("--vanilla", "-e", code),
    env = harness_env(env),
    error_on_status = FALSE,
    timeout = 120
  )
  identical(trimws(res$stdout), "TRUE")
}

# The shared ASan runtime of the compiler R builds with, or of gcc, cc or
# clang, as an absolute path; NA when none has one.
asan_runtime <- function() {
  cc <- strsplit(
    trimws(suppressWarnings(system2(
      file.path(R.home("bin"), "R"),
      c("CMD", "config", "CC"),
      stdout = TRUE,
      stderr = FALSE
    ))),
    " ",
    fixed = TRUE
  )[[1L]][1L]
  arch <- Sys.info()[["machine"]]
  for (compiler in unique(c(cc, "gcc", "cc", "clang"))) {
    if (is.na(compiler) || !nzchar(Sys.which(compiler))) {
      next
    }
    for (lib in c("libasan.so", paste0("libclang_rt.asan-", arch, ".so"))) {
      path <- suppressWarnings(system2(
        compiler,
        paste0("-print-file-name=", lib),
        stdout = TRUE,
        stderr = FALSE
      ))
      path <- trimws(path[1L])
      if (!is.na(path) && startsWith(path, "/") && file.exists(path)) {
        return(normalizePath(path))
      }
    }
  }
  NA_character_
}

# Gate A's second Linux configuration: a stock R with the compiler's ASan
# runtime in LD_PRELOAD, the way zufuzz's Configuration B starts R (design
# §10). LeakSanitizer is off: R does not free everything at exit, and its
# report would replace every campaign's exit status. NULL where the
# configuration cannot be built, with asan_preload_absent() saying why;
# with ZUFLF_GATE_A_PRELOAD=required (tools/ci/platform.sh on Ubuntu) that
# is an error, so the configuration cannot go missing silently.
asan_preload <- local({
  why <- NULL
  function() {
    if (is.null(why)) {
      why <<- asan_preload_why()
    }
    if (is.na(why)) {
      return(c(LD_PRELOAD = asan_runtime(), ASAN_OPTIONS = "detect_leaks=0"))
    }
    if (identical(Sys.getenv("ZUFLF_GATE_A_PRELOAD"), "required")) {
      stop("ZUFLF_GATE_A_PRELOAD=required, but ", why)
    }
    NULL
  }
})

# Why asan_preload() is NULL, or NA when it is not.
asan_preload_why <- function() {
  if (!identical(Sys.info()[["sysname"]], "Linux")) {
    return("LD_PRELOAD of an ASan runtime is Gate A's Linux configuration")
  }
  if (child_sanitized()) {
    return(
      "R already has a sanitizer runtime (a sanitizer job), so none is preloaded"
    )
  }
  if (is.na(asan_runtime())) {
    return("no compiler here has a shared ASan runtime")
  }
  NA_character_
}

# -- the preload (Stage E3) ---------------------------------------------------

# Configuration B's pieces on this machine, or the reason they are missing:
# clang with -fsanitize=fuzzer-no-link and its shared ASan runtime, on Linux,
# in an R with no sanitizer runtime of its own. With
# ZUFLF_PRELOAD_TEST=required (tools/ci/platform.sh on Ubuntu) a missing
# piece is an error, so the configuration cannot go missing silently.
config_b <- local({
  found <- NULL
  function() {
    if (is.null(found)) {
      found <<- config_b_find()
    }
    if (is.character(found)) {
      if (identical(Sys.getenv("ZUFLF_PRELOAD_TEST"), "required")) {
        stop("ZUFLF_PRELOAD_TEST=required, but ", found)
      }
      testthat::skip(found)
    }
    found
  }
})

config_b_find <- function() {
  if (!identical(Sys.info()[["sysname"]], "Linux")) {
    return("Configuration B (LD_PRELOAD) is Linux's")
  }
  clang <- Sys.which("clang")
  if (!nzchar(clang)) {
    return("no clang to build a target with -fsanitize=fuzzer-no-link")
  }
  if (child_sanitized()) {
    return("R already has a sanitizer runtime (a sanitizer job)")
  }
  runtime <- trimws(suppressWarnings(system2(
    clang,
    paste0(
      "-print-file-name=libclang_rt.asan-",
      Sys.info()[["machine"]],
      ".so"
    ),
    stdout = TRUE,
    stderr = FALSE
  ))[1L])
  if (is.na(runtime) || !startsWith(runtime, "/") || !file.exists(runtime)) {
    return("clang has no shared ASan runtime (libclang-rt-<v>-dev)")
  }
  dir <- tempfile("zflf-asan-target-")
  dir.create(dir)
  target <- file.path(dir, "native-asan.so")
  res <- processx::run(
    clang,
    c(
      "-shared",
      "-fPIC",
      "-g",
      "-O1",
      "-fno-omit-frame-pointer",
      "-fsanitize=address,fuzzer-no-link",
      paste0("-I", R.home("include")),
      fixture("native-asan.c"),
      "-o",
      target
    ),
    error_on_status = FALSE
  )
  if (res$status != 0L) {
    return(paste("clang cannot build the target:", res$stderr))
  }
  symbolizer <- Sys.which(c("llvm-symbolizer", "llvm-symbolizer-18"))
  symbolizer <- symbolizer[nzchar(symbolizer)]
  list(
    runtime = normalizePath(runtime),
    target = target,
    symbolizer = if (length(symbolizer)) unname(symbolizer[[1L]]) else NA
  )
}

# The environment of a campaign under Configuration B (zufuzz design §10):
# `preload` ahead of clang's ASan runtime, or the runtime alone when it is
# NULL, with zufuzz's documented ASan options and the link-order check off.
config_b_env <- function(b, preload = preload_path(), target = TRUE) {
  env <- c(
    LD_PRELOAD = paste(c(preload, b$runtime), collapse = ":"),
    ASAN_OPTIONS = paste0(
      "detect_leaks=0:alloc_dealloc_mismatch=0:",
      "allocator_may_return_null=1:abort_on_error=1:",
      "verify_asan_link_order=0"
    )
  )
  if (target) {
    env[["ZUFLF_TEST_ASAN_TARGET"]] <- b$target
  }
  if (!is.na(b$symbolizer)) {
    env[["ASAN_SYMBOLIZER_PATH"]] <- b$symbolizer
  }
  env
}

# N and M of libFuzzer's own `INFO: Loaded N modules (M inline 8-bit
# counters)` line, c(0, 0) when it printed none, and the fixture's R sites.
loaded_line <- function(stderr) {
  line <- log_line(stderr, "^INFO: Loaded [0-9]+ modules ")
  nm <- if (is.na(line)) {
    c(0, 0)
  } else {
    as.numeric(regmatches(line, gregexpr("[0-9]+", line))[[1L]][1:2])
  }
  sites <- log_line(stderr, "^zufuzz fixture: sites ")
  c(
    modules = nm[[1L]],
    counters = nm[[2L]],
    sites = as.numeric(sub(".* sites ", "", sites))
  )
}
