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
# process of the executable `exe` started with `preload` in LD_PRELOAD:
# "exe", else the first object that defines it in the order ld.so searches
# them, the preloaded objects (the r-hub gcc-asan image's R and Rscript
# preload libasan, #28) and then the ones `exe` needs (ldd's order); NA
# when none does. Linux only (ldd). A preload entry that is not a path is
# skipped: ld.so would search the library path for it, which ldd does not
# tell.
sancov_definer <- function(exe, preload = Sys.getenv("LD_PRELOAD")) {
  sym <- "__sanitizer_cov_8bit_counters_init"
  if (sym %in% names(defined_symbols(exe))) {
    return("exe")
  }
  # ld.so splits LD_PRELOAD at spaces and colons.
  pre <- unlist(strsplit(preload, "[: ]+"))
  pre <- pre[grepl("/", pre, fixed = TRUE) & file.exists(pre)]
  ldd <- system2("ldd", shQuote(exe), stdout = TRUE)
  libs <- sub("^.*=> (\\S+) .*$", "\\1", grep("=> /", ldd, value = TRUE))
  for (lib in c(pre, libs)) {
    if (sym %in% names(defined_symbols(lib))) {
      return(lib)
    }
  }
  NA_character_
}
