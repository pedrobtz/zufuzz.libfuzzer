# The workload for .github/workflows/alloc-failure.yaml (Stage E4, #13):
# r-actions' alloc-failure.yml runs it once per allocation, failing a
# different one each time. It runs every path of the bridge that allocates
# in this process: the probes (driver_help(), help_flags(), region_size(),
# global_symbol()), then zflf_run_driver() over a 64-site region with a
# coverage writer, as zufuzz's fuzz(engine = "libfuzzer") calls it, with
# -help=1 so that the driver returns rather than fuzz: argv's calloc and
# strdup()s, the PC table and the coverage sums (src/bridge.cpp), and the
# R objects it preserves. Keep it short; the sweep multiplies it.
#
# Run from anywhere, with zufuzz and zufuzz.libfuzzer installed. Every error
# goes to the handler below, which prints the condition's class and message
# before R stops; the workflow reads that line. An injected failure must end
# in the bridge's own "zufuzz.libfuzzer: cannot allocate" or in R's
# allocation error. A failed stopifnot() is a wrong result after an absorbed
# failure, and the sweep reports it.
#
# After a failure inside zflf_run_driver() the handler calls it again, with
# every allocation available: it allocates before it registers anything, so
# a second call starts over (#13). If that second call fails, the handler
# kills R with SIGKILL, which the sweep reports as a crash. A failure
# anywhere else is R's or zufuzz's (a lazy load that failed leaves R's
# promises broken, so nothing after it is the bridge's to answer for), and
# ends the run with its error. Each step says so on stderr first, so a run
# that ends without an error line says where it was; warnings print at
# once, so that "cannot open the connection" carries its reason.
# No regular expression: R's TRE compiler is not this package's, and a
# failed allocation in it errors or crashes on its own (the second sweep,
# run 48468453360), so the checks match text with startsWith() and
# fixed = TRUE.

options(warn = 1)
step <- function(name) {
  cat("alloc-exercise: step ", name, "\n", sep = "", file = stderr())
}

suppressPackageStartupMessages(library(zufuzz.libfuzzer))
ns <- asNamespace("zufuzz.libfuzzer")
counter_alloc <- zufuzz:::counter_alloc
argv <- c("zflf-alloc", "-detect_leaks=0", "-help=1")
sites <- 64L
in_driver <- FALSE

run_driver <- function() {
  hits <- NULL
  in_driver <<- TRUE
  rc <- .Call(
    ns$native("zflf_run_driver"),
    argv,
    function(bytes) FALSE,
    function(h) hits <<- h
  )
  in_driver <<- FALSE
  # -help=1 returns 0 before any input; the coverage report was written
  # once, before the driver, over no input: every site at 0.
  stopifnot(identical(rc, 0L), identical(hits, integer(sites)))
}

withCallingHandlers(
  {
    step("probes")
    help <- ns$driver_help("zflf-alloc")
    stopifnot(
      identical(help$status, 0L),
      any(startsWith(help$output, "Usage:")),
      length(ns$help_flags()) > 50L
    )
    step("region")
    counter_alloc(sites)
    stopifnot(
      identical(ns$region_size(), as.double(sites)),
      isTRUE(ns$global_symbol("LLVMFuzzerRunDriver"))
    )
    step("driver")
    run_driver()
    step("done")
  },
  error = function(e) {
    cat(
      "alloc-exercise: ",
      paste(class(e), collapse = "/"),
      ": ",
      conditionMessage(e),
      "\n",
      sep = "",
      file = stderr()
    )
    if (!in_driver) {
      return()
    }
    step("second call")
    again <- tryCatch(
      {
        run_driver()
        "ok"
      },
      error = function(e2) conditionMessage(e2)
    )
    # A driver that already ran (the failure came after it) refuses a
    # second run, as it must.
    if (!identical(again, "ok") && !grepl("already run", again, fixed = TRUE)) {
      cat(
        "alloc-exercise: the second call failed:",
        again,
        "\n",
        file = stderr()
      )
      tools::pskill(Sys.getpid(), tools::SIGKILL)
    }
  }
)
