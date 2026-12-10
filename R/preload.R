#' The object to preload for a sanitized target
#'
#' A target package built with AddressSanitizer runs under the in-process
#' engine on a stock R (zufuzz's Configuration B) only with the sanitizer
#' runtime preloaded, and its coverage reaches libFuzzer only if libFuzzer's
#' sancov callbacks come before the runtime's, which define them too, as
#' no-ops. `preload_path()` is that libFuzzer: preload it ahead of the
#' runtime of the compiler that built the target, and tell ASan its runtime
#' is not first on purpose.
#'
#' The object holds libFuzzer and a small glue, nothing of R's, and defines
#' no function a sanitizer intercepts. When it is loaded, this package's
#' bridge drives it, and at the first input checks libFuzzer's `INFO: Loaded
#' N modules (M inline 8-bit counters)` line: `M` above R's own sites means
#' native counters arrived. Where none did under a sanitizer or a preload, it
#' prints a warning saying why.
#'
#' Linux is the supported platform. macOS builds the object, but System
#' Integrity Protection removes `DYLD_INSERT_LIBRARIES` before `Rscript`
#' reaches R, so it is not loaded there.
#'
#' @return The absolute path of the preload object. An error of class
#'   `zufuzz_libfuzzer_no_preload` when this installation has none.
#' @export
#' @examples
#' preload_path()
#'
#' \dontrun{
#' # Configuration B, from a harness that calls fuzz(engine = "libfuzzer"),
#' # for a target built with gcc -fsanitize=address (clang's runtime is
#' # libclang_rt.asan-x86_64.so, from clang -print-file-name=):
#' runtime <- system("gcc -print-file-name=libasan.so", intern = TRUE)
#' env <- zufuzz:::sanitizer_options()
#' env[["ASAN_OPTIONS"]] <- paste0(
#'   env[["ASAN_OPTIONS"]], ":verify_asan_link_order=0"
#' )
#' env[["LD_PRELOAD"]] <- paste(preload_path(), runtime, sep = ":")
#' zufuzz::fuzz_file("harness.R", corpus = "corpus", env = env)
#' }
preload_path <- function() {
  name <- preload_file()
  root <- getNamespaceInfo(asNamespace("zufuzz.libfuzzer"), "path")
  # Installed, then the source tree under pkgload::load_all().
  for (path in file.path(root, c("preload", "src"), name)) {
    if (file.exists(path)) {
      return(normalizePath(path))
    }
  }
  stop(errorCondition(
    paste0(
      "zufuzz.libfuzzer: this installation has no preload object (",
      name,
      "); reinstall the package"
    ),
    class = c("zufuzz_libfuzzer_no_preload", "zufuzz_libfuzzer_error"),
    call = NULL
  ))
}

# The preload's file name on this platform, as configure names it.
preload_file <- function(sysname = Sys.info()[["sysname"]]) {
  paste0(
    "zufuzz_preload",
    if (identical(sysname, "Darwin")) ".dylib" else ".so"
  )
}
