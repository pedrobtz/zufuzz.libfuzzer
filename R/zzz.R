# Loading the shared object.
#
# Not through useDynLib(): that loads it RTLD_LOCAL, and a target package
# loaded later could then not resolve the sancov callbacks
# (__sanitizer_cov_8bit_counters_init and friends) from the libFuzzer linked
# in here. library.dynam(local = FALSE) makes its symbols global (zufuzz
# design §10, "The symbol-resolution trap").

the <- new.env(parent = emptyenv())

.onLoad <- function(libname, pkgname) {
  the$dll <- load_dll(libname, pkgname)
  # Registered routines only (R_forceSymbols in bridge.cpp): each is looked
  # up by its registration, never by a name anything can shadow.
  the$routines <- getDLLRegisteredRoutines(the$dll)$.Call
}

.onUnload <- function(libpath) {
  if (!is.null(the$dll)) {
    dyn.unload(the$dll[["path"]])
    the$dll <- NULL
  }
}

load_dll <- function(libname, pkgname) {
  file <- paste0(pkgname, .Platform$dynlib.ext)
  root <- file.path(libname, pkgname)
  dev <- file.path(root, "src", file)
  if (!file.exists(file.path(root, "libs", file)) && file.exists(dev)) {
    # pkgload::load_all(), which loads only what useDynLib() names: the
    # object is still in src/. Load a copy, as pkgload does, so a rebuilt
    # object is not shadowed by the old one, which macOS never unloads.
    copy <- file.path(tempfile("zufuzz.libfuzzer-"), file)
    dir.create(dirname(copy))
    file.copy(dev, copy)
    return(dyn.load(copy, local = FALSE))
  }
  library.dynam(pkgname, pkgname, libname, local = FALSE)
}

# The registered .Call routine `name`.
native <- function(name) {
  the$routines[[name]]
}
