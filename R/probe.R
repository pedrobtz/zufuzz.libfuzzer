# Internal probes of the build (Stage E0). Not exported: they show that the
# shared object links the libFuzzer it should and reaches zufuzz's counter
# region, and test-build.R calls them.

# Runs LLVMFuzzerRunDriver(argv0, -help=1), which returns without starting a
# campaign, and gives its result and what it wrote to stderr.
driver_help <- function(argv0 = "zufuzz.libfuzzer") {
  out <- tempfile("zflf-help-")
  on.exit(unlink(out))
  rc <- .Call(native("zflf_driver_help"), argv0, out)
  list(status = rc, output = readLines(out, warn = FALSE))
}

# The flags the vendored FuzzerFlags.def says -help lists.
help_flags <- function() {
  .Call(native("zflf_help_flags"))
}

# How many counters zufuzz's region has, read through R_GetCCallable().
region_size <- function() {
  .Call(native("zflf_region_size"))
}

# Whether the dynamic linker finds `name` in the global scope.
global_symbol <- function(name) {
  .Call(native("zflf_global_symbol"), name)
}

# "vendored", or "external" when built with ZUFUZZ_LIBFUZZER_LIB or
# ZUFUZZ_CLANG.
libfuzzer_source <- function() {
  .Call(native("zflf_libfuzzer_source"))
}
