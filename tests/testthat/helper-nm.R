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

# Where the global scope finds __sanitizer_cov_8bit_counters_init for a
# process of the executable `exe`: "exe", the path of the first shared
# object it needs (ldd's order) that defines it, or NA. Linux only (ldd).
sancov_definer <- function(exe) {
  sym <- "__sanitizer_cov_8bit_counters_init"
  if (sym %in% names(defined_symbols(exe))) {
    return("exe")
  }
  ldd <- system2("ldd", shQuote(exe), stdout = TRUE)
  libs <- sub("^.*=> (\\S+) .*$", "\\1", grep("=> /", ldd, value = TRUE))
  for (lib in libs) {
    if (sym %in% names(defined_symbols(lib))) {
      return(lib)
    }
  }
  NA_character_
}
