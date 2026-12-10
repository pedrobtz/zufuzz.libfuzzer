# Fixture: zufuzz Stage 9's comparison targets. Each hides an R error behind
# a magic value that coverage alone cannot lead libFuzzer to; only the
# comparison hints can. ZUFLF_TEST_CMP picks the target: "eq", "in",
# "switch" or "grepl". With ZUFUZZ_NO_INSTRUMENT=1 nothing is instrumented,
# the unguided baseline; with ZUFLF_TEST_COMPARE=false the target has its
# coverage probes but no comparison sites. The engine is ZUFLF_TEST_ENGINE
# ("libfuzzer" by default; "none" for run-once, the fingerprint's oracle).
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

# Printable ASCII only: every target is, and no input can make the text
# itself an error (an embedded nul, an invalid multibyte string).
as_text <- function(data) {
  rawToChar(data[data >= as.raw(0x20) & data < as.raw(0x7f)])
}

check_eq <- function(x) {
  if (x == "zufuzz-secret") {
    stop("zufuzz fixture: solved eq")
  }
  invisible(NULL)
}

check_in <- function(x) {
  if (x %in% c("alpha-key-one", "zufuzz-member", "omega-key-two")) {
    stop("zufuzz fixture: solved in")
  }
  invisible(NULL)
}

check_switch <- function(x) {
  switch(
    x,
    "zufuzz-arm" = stop("zufuzz fixture: solved switch"),
    "other-arm-x" = 1L,
    0L
  )
  invisible(NULL)
}

check_grepl <- function(x) {
  if (grepl("zufuzz-needle", x, fixed = TRUE)) {
    stop("zufuzz fixture: solved grepl")
  }
  invisible(NULL)
}

which <- Sys.getenv("ZUFLF_TEST_CMP", "eq")
instrument(
  paste0("check_", which),
  compare = !identical(Sys.getenv("ZUFLF_TEST_COMPARE"), "false")
)
# After instrument(): the binding now holds the instrumented copy.
target <- get(paste0("check_", which))
message("zufuzz fixture: comparisons ", instrumentation_report()$n_comparisons)

fuzz(
  function(data) target(as_text(data)),
  engine = Sys.getenv("ZUFLF_TEST_ENGINE", "libfuzzer")
)
