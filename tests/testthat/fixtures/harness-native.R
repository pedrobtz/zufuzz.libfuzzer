# Fixture: a native crash on the input "zf", chosen by ZUFLF_TEST_NATIVE:
#   null  a NULL dereference (SIGSEGV)
#   ill   an undefined instruction (SIGILL)
#   bus   a read past the end of a mapped file (SIGBUS)
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

crash <- native_fixture(Sys.getenv("ZUFLF_TEST_NATIVE"))

target <- function(data) {
  if (identical(data, charToRaw("zf"))) {
    .Call(crash)
  }
  invisible(NULL)
}

fuzz(target, engine = "libfuzzer")
