# The dynamic symbols a shared object defines, as `nm` reports them: what
# dlsym() and a target package loaded later can resolve. Names without
# Darwin's leading underscore.
defined_symbols <- function(path) {
  nm <- Sys.which("nm")
  darwin <- Sys.info()[["sysname"]] == "Darwin"
  # -D on Linux reads the dynamic table; Mach-O has one table, and -g keeps
  # its external symbols. -P is the POSIX format both write: name type ...
  args <- c(if (darwin) "-g" else "-D", "-P", "--defined-only", shQuote(path))
  out <- system2(nm, args, stdout = TRUE)
  fields <- strsplit(trimws(out), " +")
  name <- vapply(fields, `[[`, "", 1L)
  type <- vapply(fields, `[[`, "", 2L)
  if (darwin) {
    name <- sub("^_", "", name)
  }
  stats::setNames(type, name)
}

skip_without_nm <- function() {
  skip_if(!nzchar(Sys.which("nm")), "nm is not on the PATH")
}

shared_object <- function() {
  the$dll[["path"]]
}
