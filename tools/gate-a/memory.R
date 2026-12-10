# Gate A's leak measurement (roadmap, Gate A; zufuzz design §16 items 3
# and 5): N consecutive escaped R errors under -fork=1 -ignore_crashes=1,
# with the resident memory of the campaign's parent process sampled as
# they happen.
#
#   Rscript tools/gate-a/memory.R [n = 10000] [out.tsv]
#
# Run from the package root with zufuzz and zufuzz.libfuzzer installed.
# Each job is the re-exec wrapper starting a fresh R, which aborts on its
# first input (harness-always.R), so the parent, the R process that called
# LLVMFuzzerRunDriver, lives through every error: whatever it keeps per job
# or per crash accumulates in it. libFuzzer's fork loop keeps, per job,
# nothing but counters (FuzzerFork.cpp, FuzzWithFork) and, per crash, the
# input it saves; its own report of what it holds is the status line's
# `corp:` and the files in its corpus. So the growth it accounts for is
# the bytes of the corpus it reports, and the limit below adds a fixed
# allowance for the allocator: 1 MiB, about 100 bytes per error over the
# 8 500 errors between the two medians, well under the smallest per-job leak (a 4 KiB
# page, a thread stack, an unreleased job record) that would show.
#
# Prints one line per sample and a summary, writes the samples to out.tsv
# when given, and exits 1 when the growth exceeds the limit or fewer than
# N errors happened.
args <- commandArgs(TRUE)
n <- if (length(args) >= 1L) as.integer(args[[1L]]) else 10000L
out <- if (length(args) >= 2L) args[[2L]] else ""
stopifnot(!is.na(n), n >= 100L)
allowance_kb <- 1024

harness <- normalizePath("tools/gate-a/harness-always.R", mustWork = TRUE)
wd <- tempfile("zflf-gate-a-memory-")
dir.create(file.path(wd, "corpus"), recursive = TRUE)
log <- file.path(wd, "campaign.log")

env <- Sys.getenv()
env <- env[setdiff(
  names(env),
  c("R_NO_SEGV_HANDLER", "ZUFUZZ_EXPECT_FINGERPRINT")
)]
env[["ZUFLF_GATE_A_LIBS"]] <- paste(.libPaths(), collapse = .Platform$path.sep)

# -runs counts executed inputs across jobs, one per job here, so the parent
# stops after n jobs; -max_total_time is only a backstop.
p <- processx::process$new(
  file.path(R.home("bin"), "Rscript"),
  c(
    "--vanilla",
    harness,
    "corpus",
    "-fork=1",
    "-ignore_crashes=1",
    paste0("-runs=", n),
    "-max_total_time=14400"
  ),
  env = env,
  wd = wd,
  stdout = log,
  stderr = "2>&1",
  cleanup_tree = TRUE
)

# The parent's memory in KiB: VmRSS on Linux; on macOS the physical
# footprint, since macOS compresses an idle process's pages and its RSS
# falls while what the process holds does not (seen: 82 MB to 7 MB in two
# minutes of the same parent).
memory_kb <- function(pid) {
  # The process can end between any two of these calls; NA ends sampling.
  if (dir.exists("/proc")) {
    status <- tryCatch(
      readLines(file.path("/proc", pid, "status"), warn = FALSE),
      error = function(e) character()
    )
    line <- grep("^VmRSS:", status, value = TRUE)
    return(if (length(line)) as.numeric(gsub("[^0-9]", "", line)) else NA_real_)
  }
  v <- tryCatch(
    suppressWarnings(system2(
      "footprint",
      c("--format", "bytes", "--noCategories", "-p", pid),
      stdout = TRUE,
      stderr = FALSE
    )),
    error = function(e) character()
  )
  hit <- regmatches(v, regexec("Footprint: ([0-9.]+) (B|KB|MB|GB)", v))
  hit <- Filter(length, hit)
  if (!length(hit)) {
    return(NA_real_)
  }
  unit <- c(B = 1 / 1024, KB = 1, MB = 1024, GB = 1024^2)[[hit[[1L]][[3L]]]]
  as.numeric(hit[[1L]][[2L]]) * unit
}
fds <- function(pid) {
  d <- file.path("/proc", pid, "fd")
  n <- tryCatch(length(list.files(d)), error = function(e) NA_integer_)
  if (dir.exists("/proc") && isTRUE(n > 0L)) n else NA_integer_
}
# Each error's job ends in libFuzzer's "deadly signal" report, which the
# parent copies from the job's log as it collects it.
deadly_count <- function() {
  lines <- if (file.exists(log)) readLines(log, warn = FALSE) else character()
  length(grep("ERROR: libFuzzer: deadly signal", lines, fixed = TRUE))
}
# The last fork status line: "#<runs>: cov: .. corp: <n> .. oom/timeout/crash: a/b/c ..".
status <- function() {
  lines <- if (file.exists(log)) readLines(log, warn = FALSE) else character()
  hit <- grep(
    "^#[0-9]+: cov: .* oom/timeout/crash: [0-9]+/[0-9]+/[0-9]+ ",
    lines,
    value = TRUE
  )
  if (!length(hit)) {
    return(c(crashes = 0, corp = 0))
  }
  last <- hit[[length(hit)]]
  c(
    crashes = as.numeric(sub(
      ".*oom/timeout/crash: [0-9]+/[0-9]+/([0-9]+) .*",
      "\\1",
      last
    )),
    corp = as.numeric(sub(".* corp: ([0-9]+) .*", "\\1", last))
  )
}

samples <- list()
pid <- p$get_pid()
started <- Sys.time()
next_print <- 0
while (p$is_alive()) {
  Sys.sleep(2)
  kb <- memory_kb(pid)
  if (is.na(kb)) {
    break
  }
  st <- status()
  samples[[length(samples) + 1L]] <- data.frame(
    seconds = round(as.numeric(difftime(Sys.time(), started, units = "secs"))),
    errors = deadly_count(),
    memory_kb = kb,
    fds = fds(pid),
    corp = st[["corp"]]
  )
  e <- samples[[length(samples)]]$errors
  if (e >= next_print) {
    cat(sprintf("errors %6d  memory %8.0f KiB  fds %s\n", e, kb, fds(pid)))
    next_print <- next_print + max(100L, n %/% 20L)
  }
}
p$wait()
samples <- do.call(rbind, samples)
if (nzchar(out)) {
  utils::write.table(samples, out, sep = "\t", quote = FALSE, row.names = FALSE)
}

lines <- readLines(log, warn = FALSE)
errors <- length(grep("ERROR: libFuzzer: deadly signal", lines, fixed = TRUE))
crashes <- status()[["crashes"]]
corpus_bytes <- sum(file.size(list.files(
  file.path(wd, "corpus"),
  full.names = TRUE
)))
# The baseline is the median over the second tenth of the errors, once R's
# and libFuzzer's start-up allocations are done; the end, the median over
# the last tenth. Medians, so that one sample taken while the parent
# collects a job does not decide either.
tenth <- max(1L, n %/% 10L)
warm <- samples[
  samples$errors >= tenth & samples$errors < 2L * tenth,
  ,
  drop = FALSE
]
last <- samples[samples$errors >= errors - tenth, , drop = FALSE]
base <- stats::median(warm$memory_kb)
end <- stats::median(last$memory_kb)
growth <- end - base
span <- stats::median(last$errors) - stats::median(warm$errors)
limit <- corpus_bytes / 1024 + allowance_kb

cat("\n")
cat(sprintf(
  "platform:          %s, %s\n",
  R.version$platform,
  R.version.string
))
cat(sprintf(
  "escaped errors:    %d deadly-signal reports (libFuzzer's last status line: %d crashes)\n",
  errors,
  crashes
))
cat(sprintf(
  "parent memory:     %.0f KiB over errors %d-%d, %.0f KiB over the last %d, peak %.0f KiB\n",
  base,
  tenth,
  2L * tenth,
  end,
  tenth,
  max(samples$memory_kb)
))
cat(sprintf(
  "growth:            %.0f KiB over %.0f errors (%.1f bytes per error)\n",
  growth,
  span,
  1024 * growth / max(1, span)
))
if (!all(is.na(samples$fds))) {
  cat(sprintf(
    "open fds:          %d to %d\n",
    min(samples$fds, na.rm = TRUE),
    max(samples$fds, na.rm = TRUE)
  ))
}
cat(sprintf(
  "libFuzzer corpus:  %d inputs, %.0f bytes\n",
  max(samples$corp),
  corpus_bytes
))
cat(sprintf(
  "limit:             %.0f KiB (corpus + %d KiB allowance)\n",
  limit,
  allowance_kb
))
cat(sprintf(
  "elapsed:           %.0f s\n",
  as.numeric(difftime(Sys.time(), started, units = "secs"))
))

ok <- errors >= n && growth <= limit
if (!all(is.na(samples$fds))) {
  # A job's pipes are open while it runs, so compare the least seen in
  # the second and the last tenth of the errors: a leak raises the floor.
  ok <- ok && min(last$fds, na.rm = TRUE) <= min(warm$fds, na.rm = TRUE)
}
cat(if (ok) "PASS\n" else "FAIL\n")
if (!ok) {
  cat(tail(lines, 40), sep = "\n")
  quit(status = 1L)
}
