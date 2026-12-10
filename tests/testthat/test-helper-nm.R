# defined_symbols() decides test-build.R's symbol checks, so a helper that
# read nothing would pass "main is absent" vacuously.

test_that("defined_symbols() reads this package's own entry point", {
  skip_without_nm()
  syms <- defined_symbols(shared_object())
  expect_gt(length(syms), 100L)
  expect_true("R_init_zufuzz_libfuzzer" %in% names(syms))
  # A routine the object only calls is undefined there, not listed.
  expect_false("Rf_allocVector" %in% names(syms))
})

# sancov_definer() decides which reason test-preload.R expects in an R with
# a sanitizer runtime (#25), so it must find a definition where one is.
test_that("sancov_definer() finds the registration call where it is defined", {
  skip_without_nm()
  skip_if_not(identical(Sys.info()[["sysname"]], "Linux"), "ldd is Linux's")
  # The package's own object defines it (libFuzzer is linked in).
  expect_identical(sancov_definer(shared_object()), "exe")
  # A plain R defines it nowhere it loads at startup.
  skip_if(child_sanitized(), "R has a sanitizer runtime (a sanitizer job)")
  expect_identical(
    sancov_definer(file.path(R.home("bin"), "exec", "R")),
    NA_character_
  )
})
