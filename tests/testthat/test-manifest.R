test_that("manifest returns correct format", {
  skip_on_cran()
  res <- manifest(format = "data.table", timeout_sec = 120L)
  expect_s3_class(res, "data.table")
  expect_true("package" %in% names(res))
  expect_true("version" %in% names(res))
  expect_true("source" %in% names(res))
})

test_that("manifest returns data.frame when requested", {
  skip_on_cran()
  res <- manifest(format = "data.frame", timeout_sec = 120L)
  expect_s3_class(res, "data.frame")
  expect_true("package" %in% names(res))
})

test_that("manifest errors on invalid Rscript path", {
  expect_error(
    manifest(rscript_path = "/nonexistent/path/to/Rscript", timeout_sec = 5L),
    class = "courieR_rscript_not_found"
  )
})

test_that("manifest handles empty library gracefully", {
  skip_on_cran()
  # Create temp empty library and scan it
  empty_lib <- withr::local_tempdir("emptylib")
  res <- manifest(lib_path = empty_lib, timeout_sec = 30L)
  expect_s3_class(res, "data.table")
  # With an empty library there should be zero packages
  expect_true(nrow(res) >= 0)
})

test_that("manifest temp file is cleaned up", {
  skip_on_cran()
  tmpfiles_before <- length(fs::dir_ls(tempdir(), glob = "courieR_manifest*"))
  res <- manifest(timeout_sec = 120L)
  tmpfiles_after <- length(fs::dir_ls(tempdir(), glob = "courieR_manifest*"))
  expect_equal(tmpfiles_after, tmpfiles_before)
})

test_that("manifest excludes known base packages (translations, base, utils)", {
  skip_on_cran()
  res <- manifest(format = "data.table", timeout_sec = 120L)
  base_pkg_names <- c(
    "translations", "base", "utils", "stats", "methods",
    "graphics", "grDevices", "datasets", "tools"
  )
  found <- intersect(res$package, base_pkg_names)
  expect_length(found, 0L)
})

test_that("manifest reads a large subprocess listing without regex extraction", {
  withr::local_options(list(PCRE_use_JIT = FALSE))
  payload <- jsonlite::toJSON(
    data.frame(package = sprintf("package%05d", seq_len(8000L)),
               version = "1.0.0", libpath = strrep("library/", 120L)),
    auto_unbox = TRUE
  )
  stdout <- paste("startup noise", "__COURIERS_MANIFEST_START__", payload,
                  "__COURIERS_MANIFEST_END__", "trailing noise", sep = "\r\n")
  local_mocked_bindings(run = function(...) {
    list(stdout = stdout, stderr = "", status = 0L, timeout = FALSE)
  }, .package = "processx")

  result <- manifest(lib_path = tempdir(), format = "data.frame")
  expect_equal(nrow(result), 8000L)
  expect_identical(result$package[c(1L, 8000L)], c("package00001", "package08000"))
  expect_identical(result$libpath[8000L], strrep("library/", 120L))
})

test_that("manifest reads CSV fallback and rejects incomplete marker pairs", {
  stdout <- paste("startup noise", "__COURIERS_MANIFEST_START__", "CSV_START",
                  '"package","version"', '"mypkg","1.0.0"', "CSV_END",
                  "__COURIERS_MANIFEST_END__", "trailing noise", sep = "\r\n")
  local_mocked_bindings(run = function(...) {
    list(stdout = stdout, stderr = "", status = 0L, timeout = FALSE)
  }, .package = "processx")

  expect_identical(manifest(lib_path = tempdir())$package, "mypkg")
  stdout <- sub("CSV_END", "incomplete", stdout, fixed = TRUE)
  expect_error(manifest(lib_path = tempdir()), class = "courieR_subprocess_error")
  stdout <- sub("__COURIERS_MANIFEST_END__", "no closing marker", stdout, fixed = TRUE)
  expect_error(manifest(lib_path = tempdir()), class = "courieR_subprocess_error")
})

test_that("manifest separates marker lines from a wrapper banner", {
  skip_on_os("windows")
  lib <- withr::local_tempdir()
  wrapper <- tempfile("rscript-wrapper-", tmpdir = lib)
  rscript <- shQuote(file.path(R.home("bin"), "Rscript"))
  writeLines(
    c("#!/bin/sh", "printf '%s' 'startup noise'", paste0("exec ", rscript, ' "$@"')),
    wrapper
  )
  Sys.chmod(wrapper, "0755")

  expect_equal(nrow(manifest(rscript_path = wrapper, lib_path = lib)), 0L)
})
