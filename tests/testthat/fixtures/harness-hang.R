# Fixture: hangs on the input "zf" and on nothing else (zufuzz Stage 6's two
# hang fixtures), chosen by ZUFLF_TEST_HANG:
#   repeat  an R `repeat {}`
#   busy    a C loop that never calls R_CheckUserInterrupt(), from the
#           native fixture library
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

how <- Sys.getenv("ZUFLF_TEST_HANG")
busy <- if (identical(how, "busy")) native_fixture("busy")

target <- function(data) {
  if (identical(data, charToRaw("zf"))) {
    if (identical(how, "busy")) {
      .Call(busy)
    } else {
      repeat {}
    }
  }
  invisible(NULL)
}

fuzz(target, engine = "libfuzzer")
