# Fixture: each input appends its bytes to ZUFLF_TEST_LOG and keeps a 1 MB
# vector for the rest of the process, so every input ends with more
# mallocs than frees: the condition on which libFuzzer, with a sanitizer
# runtime in the process and -detect_leaks=1, runs it a second time
# (Gate A, #20). Never errors.
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

log <- Sys.getenv("ZUFLF_TEST_LOG")
kept <- list()

target <- function(data) {
  cat(rawToChar(data), "\n", file = log, append = TRUE, sep = "")
  kept[[length(kept) + 1L]] <<- raw(1e6)
  invisible(NULL)
}

fuzz(target, engine = "libfuzzer")
