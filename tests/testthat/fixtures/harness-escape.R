# Fixture: R leaves the target in ways zufuzz's own tryCatch() does not
# catch, chosen by ZUFLF_TEST_ESCAPE:
#   before_each  an error from before_each, which runs outside the target
#   restart      invokeRestart("abort") on "zf", a jump that is no error
#   quit         quit(status = 3) on "zf"
source(Sys.getenv("ZUFLF_TEST_PRELUDE"))

how <- Sys.getenv("ZUFLF_TEST_ESCAPE")
is_zf <- function(data) identical(data, charToRaw("zf"))

target <- function(data) {
  if (is_zf(data)) {
    switch(
      how,
      restart = invokeRestart("abort"),
      quit = quit(save = "no", status = 3L)
    )
  }
  invisible(NULL)
}

before <- if (identical(how, "before_each")) {
  function() stop("zufuzz.libfuzzer fixture: before_each failed")
}

fuzz(target, engine = "libfuzzer", before_each = before)
