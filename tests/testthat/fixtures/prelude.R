# Sourced by every harness fixture first: the library paths of the test
# process, the native fixture library, and gctorture when the test process
# runs under it.
paths <- Sys.getenv("ZUFLF_TEST_LIBS")
if (nzchar(paths)) {
  .libPaths(c(
    strsplit(paths, .Platform$path.sep, fixed = TRUE)[[1L]],
    .libPaths()
  ))
}
suppressPackageStartupMessages(library(zufuzz))

# The routine `zflf_fx_<what>` of the native fixture library
# (fixtures/native.c, compiled by the test helper).
native_fixture <- function(what) {
  dll <- dyn.load(Sys.getenv("ZUFLF_TEST_NATIVE_LIB"))
  getNativeSymbolInfo(paste0("zflf_fx_", what), dll)
}

# From here on the campaign, the bridge's callback included, runs under the
# test process's gctorture step.
torture <- Sys.getenv("ZUFLF_TEST_GCTORTURE")
if (nzchar(torture)) {
  gctorture2(as.integer(torture))
}
