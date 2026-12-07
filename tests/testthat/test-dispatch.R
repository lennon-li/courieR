test_that("dispatch works", {
  project <- withr::local_tempdir()
  withr::local_dir(project)
  writeLines("write('profile', 'startup.log', append = TRUE)", ".Rprofile")
  res <- dispatch(project, "cat('stdout'); message('stderr'); 1+1", "baseline", "test")
  expect_equal(res$status, "running")
  expect_true(inherits(res$process, "r_process"))
  expect_true(all(file.exists(res$stdout_path, res$stderr_path)))
  res$process$wait(10000L)
  expect_identical(res$process$get_result(), 2)
  expect_identical(readLines(res$stdout_path, warn = FALSE), "stdout")
  expect_identical(readLines(res$stderr_path), "stderr")
  expect_identical(readLines("startup.log"), "profile")

  rerun <- dispatch(project, "Sys.sleep(1)", "baseline", "test")
  expect_length(readLines(rerun$stdout_path), 0L)
  rerun$process$wait(10000L)
  expect_false(rerun$process$is_alive())
})

test_that("dispatch uses the supplied Rscript", {
  skip_on_os("windows")
  project <- withr::local_tempdir()
  withr::local_dir(project)
  writeLines("file.create('profile-loaded')", ".Rprofile")
  wrapper <- file.path(project, "Rscript")
  rscript <- shQuote(file.path(R.home("bin"), "Rscript"))
  writeLines(c("#!/bin/sh", "export COURIER_WRAPPER=selected",
               paste0("exec ", rscript, ' "$@"')), wrapper)
  Sys.chmod(wrapper, "0755")
  job <- dispatch(
    project, function() Sys.getenv("COURIER_WRAPPER"), "baseline", "test",
    rscript_path = wrapper, timeout_sec = Inf
  )
  job$process$wait(10000L)
  expect_identical(job$process$get_result(), "selected")
  expect_false(file.exists("profile-loaded"))
})

test_that("dispatch stops a job at its elapsed timeout", {
  project <- withr::local_tempdir()
  executable_name <- if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript"
  rscript <- file.path(R.home("bin"), executable_name)
  for (executable in list(NULL, rscript)) {
    job <- dispatch(project, quote(Sys.sleep(15)), "baseline", "test",
                    rscript_path = executable, timeout_sec = 0.5)
    job$process$wait(10000L)
    expect_false(job$process$is_alive())
    expect_error(job$process$get_result(), "Dispatch timed out after 0.5 seconds", fixed = TRUE)
    expect_true(any(grepl("Dispatch timed out", readLines(job$stderr_path), fixed = TRUE)))
  }
})

test_that("the dispatch handle can stop a selected Rscript's process tree", {
  skip_on_os("windows")
  project <- withr::local_tempdir()
  pid_path <- file.path(project, "child.pid")
  job <- dispatch(
    project,
    quote({
      system2("sh", c("-c", shQuote("echo $$ > child.pid; exec sleep 30")),
              wait = FALSE)
      Sys.sleep(30)
    }),
    "baseline", "tree", rscript_path = file.path(R.home("bin"), "Rscript")
  )
  withr::defer(if (job$process$is_alive()) job$process$kill_tree())
  deadline <- proc.time()[["elapsed"]] + 10
  while (!isTRUE(file.size(pid_path) > 0) && proc.time()[["elapsed"]] < deadline) {
    Sys.sleep(0.02)
  }
  expect_true(isTRUE(file.size(pid_path) > 0))
  pid <- scan(pid_path, what = integer(), quiet = TRUE)
  killed <- unname(job$process$kill_tree())
  if (length(pid) == 1L && !pid %in% killed) tools::pskill(pid)
  expect_length(pid, 1L)
  expect_true(pid %in% killed)
  job$process$wait(10000L)
  expect_false(job$process$is_alive())
})
