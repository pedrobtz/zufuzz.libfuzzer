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
