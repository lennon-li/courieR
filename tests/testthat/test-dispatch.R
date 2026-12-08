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

test_that("the dispatch handle stops a selected Rscript and its R child", {
  skip_on_os("windows")
  project <- withr::local_tempdir()
  pid_paths <- file.path(project, c("selected.pid", "child.pid"))
  # macOS can block processx from inspecting the environment of system
  # binaries such as /bin/sleep. Exercise an actual nested R job instead.
  writeLines(c(
    "writeLines(as.character(Sys.getpid()), 'child.pid.tmp')",
    "stopifnot(file.rename('child.pid.tmp', 'child.pid'))",
    "Sys.sleep(30)"
  ), file.path(project, "child.R"))
  job <- dispatch(
    project,
    quote({
      system2(file.path(R.home("bin"), "Rscript"),
              c("--vanilla", "child.R"), wait = FALSE)
      writeLines(as.character(Sys.getpid()), "selected.pid.tmp")
      stopifnot(file.rename("selected.pid.tmp", "selected.pid"))
      Sys.sleep(30)
    }),
    "baseline", "tree", rscript_path = file.path(R.home("bin"), "Rscript")
  )
  handles <- list()
  running <- function(handle) {
    tryCatch(
      ps::ps_is_running(handle) &&
        !ps::ps_status(handle) %in% c("zombie", "dead"),
      no_such_process = function(e) FALSE,
      zombie_process = function(e) FALSE
    )
  }
  withr::defer({
    if (job$process$is_alive()) job$process$kill_tree()
    for (handle in handles) try(ps::ps_kill(handle), silent = TRUE)
  })

  deadline <- proc.time()[["elapsed"]] + 10
  while (!all(file.exists(pid_paths)) && proc.time()[["elapsed"]] < deadline) {
    Sys.sleep(0.02)
  }
  if (!all(file.exists(pid_paths))) stop("The nested R job did not start.")
  handles <- lapply(pid_paths, function(path) {
    ps::ps_handle(as.integer(readLines(path, n = 1L)))
  })
  expect_true(all(vapply(handles, running, logical(1))))

  job$process$kill_tree()
  job$process$wait(5000L)
  deadline <- proc.time()[["elapsed"]] + 2
  while (any(vapply(handles, running, logical(1))) &&
         proc.time()[["elapsed"]] < deadline) {
    Sys.sleep(0.02)
  }
  # Check actual liveness before the deferred fallback cleanup runs.
  expect_false(job$process$is_alive())
  expect_false(running(handles[[1L]]))
  expect_false(running(handles[[2L]]))
})
