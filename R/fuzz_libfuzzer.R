# The in-process engine: what zufuzz's fuzz(engine = "libfuzzer") calls.
#
# zufuzz finds libfuzzer_engine() by name in this namespace (zufuzz design
# §4, "In-process"; §15). It hands over
#
#   run_input  function(bytes): the target invocation, fingerprint gate,
#              diagnostic and sidecar, shared with zufuzz's other engines;
#              TRUE once it has reported a finding, FALSE otherwise
#   args       libFuzzer's arguments: zufuzz's defaults, the harness's own,
#              then the named flags
#   harness    the harness script's path, NA when R runs no script
#   wrapper    where to write the re-exec wrapper, .zufuzz/bin/<sha1>.sh
#   coverage   with coverage_out only: function(hits) writing zufuzz's
#              run-once coverage report for the hit counts given; the bridge
#              keeps the campaign's sums and calls it whenever they change
#              (Stage E2)
#
# and has already switched the counter sink to "libfuzzer". This side writes
# the wrapper, makes it argv[0], puts -detect_leaks=0 before `args`
# (driver_argv()), and calls the driver, which never returns.

libfuzzer_engine <- function(
  run_input,
  args,
  harness,
  wrapper,
  coverage = NULL
) {
  if (
    !is.character(harness) ||
      length(harness) != 1L ||
      is.na(harness) ||
      !is.character(wrapper) ||
      length(wrapper) != 1L ||
      is.na(wrapper)
  ) {
    # libFuzzer re-executes argv[0] for -fork, -jobs and -minimize_crash,
    # and `Rscript -e` leaves nothing to re-execute.
    stop(errorCondition(
      paste0(
        "zufuzz.libfuzzer: engine \"libfuzzer\" runs from a harness ",
        "script (Rscript harness.R corpus/), not from R code given with -e"
      ),
      class = c("zufuzz_libfuzzer_no_harness", "zufuzz_libfuzzer_error"),
      call = NULL
    ))
  }
  argv0 <- write_wrapper(wrapper, harness)
  .Call(
    native("zflf_run_driver"),
    driver_argv(argv0, args),
    run_input,
    coverage
  )
}

# The driver's argv: the wrapper, libFuzzer's -detect_leaks=0, then zufuzz's
# arguments. With a sanitizer runtime in the process (zufuzz's
# Configurations A and B, or ASan preloaded), libFuzzer runs an input a
# second time whenever it allocated more than it freed, which an R target
# nearly always does, until it gives up after 1000 inputs
# (TryDetectingAMemoryLeak). That broke run-once's per-input semantics,
# before_each, rng_seed, gc_torture and the coverage_out sums, under ASan
# (Gate A, 2026-12-10). First, so that a user's own -detect_leaks=1, later
# in argv, still wins: libFuzzer's flags are last-wins.
driver_argv <- function(argv0, args) {
  c(argv0, "-detect_leaks=0", args)
}

# The re-exec wrapper (design §4, "Timeouts, memory, interrupts"; §8):
# libFuzzer runs argv[0] with its own arguments for -fork, -jobs and
# -minimize_crash, and a harness is `Rscript harness.R`, not a program. The
# wrapper sets R_NO_SEGV_HANDLER, which R reads only at startup, so that
# every re-executed R leaves SIGSEGV, SIGILL and SIGBUS to libFuzzer. Rscript
# is named by its absolute path, so the wrapper runs the same R whatever
# PATH a child has. Written beside itself and renamed into place, so a
# concurrent campaign never runs half a file. Returns its absolute path.
write_wrapper <- function(
  path,
  harness,
  rscript = file.path(R.home("bin"), "Rscript")
) {
  dir <- dirname(path)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  if (!dir.exists(dir)) {
    stop(errorCondition(
      sprintf(
        "zufuzz.libfuzzer: cannot create %s for the re-exec wrapper",
        dir
      ),
      class = "zufuzz_libfuzzer_error",
      call = NULL
    ))
  }
  lines <- c(
    "#!/bin/sh",
    "# Written by zufuzz.libfuzzer. libFuzzer runs this as argv[0] for",
    "# -fork, -jobs and -minimize_crash.",
    "R_NO_SEGV_HANDLER=1",
    "export R_NO_SEGV_HANDLER",
    paste(
      "exec",
      shell_quote(rscript),
      "--vanilla",
      shell_quote(harness),
      "\"$@\""
    )
  )
  tmp <- tempfile(".wrapper-", tmpdir = dir)
  con <- file(tmp, open = "wb")
  writeLines(enc2utf8(lines), con, useBytes = TRUE)
  close(con)
  Sys.chmod(tmp, "0755", use_umask = FALSE)
  # Its warning is replaced by the classed error below.
  if (!suppressWarnings(file.rename(tmp, path))) {
    unlink(tmp)
    stop(errorCondition(
      sprintf("zufuzz.libfuzzer: cannot write the re-exec wrapper %s", path),
      class = "zufuzz_libfuzzer_error",
      call = NULL
    ))
  }
  normalizePath(path)
}

# One POSIX shell word, whatever `x` holds: single-quoted, with each single
# quote closed, escaped and reopened.
shell_quote <- function(x) {
  paste0("'", gsub("'", "'\\''", x, fixed = TRUE), "'")
}
