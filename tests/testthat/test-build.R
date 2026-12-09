# Stage E0: the shared object links the libFuzzer it should, exposes its
# interface globally, and reaches zufuzz's counter region.

test_that("the shared object defines libFuzzer's interface and no main", {
  skip_without_nm()
  syms <- defined_symbols(shared_object())
  expect_identical(unname(syms["LLVMFuzzerRunDriver"]), "T")
  expect_identical(unname(syms["__sanitizer_cov_8bit_counters_init"]), "T")
  # FuzzerMain.cpp is not vendored: libFuzzer is driven, never the program.
  expect_false("main" %in% names(syms))
})

test_that("LLVMFuzzerRunDriver runs with our argv and lists the vendored flags", {
  argv0 <- paste0("zflf-probe-", paste(sample(letters, 12), collapse = ""))
  res <- driver_help(argv0)
  expect_identical(res$status, 0L)
  # PrintHelp() echoes argv[0]: the driver parsed the argv we passed.
  expect_true(any(startsWith(res$output, paste(argv0, "[-flag1=val1"))))
  # The flag table it prints, one " name<pad>\t<default>\t<description>"
  # line each, against the vendored FuzzerFlags.def.
  lines <- grep("^ [a-z_0-9]+ *\t-?[0-9]+\t", res$output, value = TRUE)
  printed <- sub("^ ([a-z_0-9]+).*", "\\1", lines)
  if (libfuzzer_source() == "vendored") {
    expect_identical(printed, help_flags())
  } else {
    # An external archive has its own release's flags; the core ones are in
    # every release since LLVMFuzzerRunDriver existed.
    expect_true(all(c("runs", "seed", "max_len", "timeout") %in% printed))
  }
})

test_that("driver_help() refuses an argv0 that is not one string", {
  expect_error(.Call(native("zflf_driver_help"), NA_character_, tempfile()))
  expect_error(.Call(native("zflf_driver_help"), 1, tempfile()))
  expect_error(.Call(native("zflf_driver_help"), c("a", "b"), tempfile()))
  expect_error(.Call(native("zflf_driver_help"), "a", NA_character_))
  expect_error(
    .Call(native("zflf_driver_help"), "a", file.path(tempfile(), "no", "dir")),
    "cannot open"
  )
})

test_that("zufuzz's counter region is reached through R_GetCCallable()", {
  old <- zufuzz:::counter_size()
  withr::defer(zufuzz:::counter_alloc(old))
  for (n in c(0, 1, 32, 4096)) {
    zufuzz:::counter_alloc(n)
    # zufuzz's own view of the region it allocated is the oracle.
    expect_identical(zufuzz:::counter_size(), n)
    expect_identical(region_size(), n)
  }
})

test_that("libFuzzer's symbols are global, so a later target resolves them", {
  # A name nothing defines: the probe can answer FALSE.
  expect_false(global_symbol("zflf_no_such_symbol_anywhere"))
  expect_true(global_symbol("LLVMFuzzerRunDriver"))
  expect_true(global_symbol("__sanitizer_cov_8bit_counters_init"))
  expect_error(global_symbol(NA_character_))
})
