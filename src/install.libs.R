# Installs the package's shared object, as R would, and the preload object
# (zufuzz_preload, Stage E3) under preload/, where preload_path() finds it.
# Run by R CMD INSTALL in src/, with R_PACKAGE_DIR, R_ARCH and SHLIB_EXT set.
shlib <- paste0(R_PACKAGE_NAME, SHLIB_EXT)
libs <- file.path(R_PACKAGE_DIR, paste0("libs", R_ARCH))
dir.create(libs, recursive = TRUE, showWarnings = FALSE)
stopifnot(file.copy(shlib, file.path(libs, shlib), overwrite = TRUE))
if (file.exists("symbols.rds")) {
  file.copy("symbols.rds", file.path(libs, "symbols.rds"), overwrite = TRUE)
}
preload <- Sys.glob("zufuzz_preload.*")
preload <- preload[!grepl("\\.o$", preload)]
stopifnot(length(preload) == 1L)
dest <- file.path(R_PACKAGE_DIR, "preload")
dir.create(dest, recursive = TRUE, showWarnings = FALSE)
stopifnot(file.copy(preload, file.path(dest, preload), overwrite = TRUE))
