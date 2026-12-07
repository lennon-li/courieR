#' Run an R command in the background and log output
#'
#' @param project_path Path to the project
#' @param expr R code as text, a quoted expression, or a zero-argument function.
#' @param phase Character: "baseline" or "post_migration"
#' @param label Character: "document", "test", or "check"
#' @param rscript_path Optional path to the Rscript executable. By default the
#'   job uses the running R installation. A supplied executable runs with
#'   `--vanilla` and its own library paths.
#' @param timeout_sec Maximum elapsed seconds for the job. Use `Inf` to
#'   disable the timeout.
#' @return A list with process info
#' @examples
#' \donttest{
#'   tmp <- tempdir()
#'   job <- dispatch(tmp, "message('hello')", "baseline", "document")
#'   job$process$wait()
#'   job$process$get_result()
#' }
#' @export
dispatch <- function(project_path, expr, phase, label, rscript_path = NULL, timeout_sec = 600L) {
  if (!is.numeric(timeout_sec) || length(timeout_sec) != 1L ||
      is.na(timeout_sec) || timeout_sec <= 0) {
    cli::cli_abort("{.arg timeout_sec} must be a positive number of seconds or Inf.")
  }
  if (!is.null(rscript_path)) {
    if (!is.character(rscript_path) || length(rscript_path) != 1L ||
        is.na(rscript_path) || !fs::file_exists(rscript_path)) {
      cli::cli_abort("Rscript not found.", class = "courieR_rscript_not_found")
    }
    rscript_path <- as.character(fs::path_real(rscript_path))
  }

  start_time <- Sys.time()

  project_path <- as.character(fs::path_real(project_path))
  base_dir <- open_depot(project_path)
  log_dir <- fs::path(base_dir, "logs", phase)
  fs::dir_create(log_dir)

  stdout_path <- fs::path(log_dir, paste0(label, "_stdout.txt"))
  stderr_path <- fs::path(log_dir, paste0(label, "_stderr.txt"))
  if (!all(file.create(c(stdout_path, stderr_path), showWarnings = FALSE))) {
    cli::cli_abort("Could not create dispatch logs in {.path {log_dir}}.")
  }

  proc <- tryCatch(
    callr::r_bg(
      func = dispatch_job,
      args = list(
        expr = expr, rscript_path = rscript_path, timeout_sec = timeout_sec,
        start_time = start_time, stdout_path = stdout_path, stderr_path = stderr_path,
        project_profile = file.exists(".Rprofile")
      ),
      wd = project_path,
      user_profile = FALSE,
      cleanup_tree = TRUE
    ),
    error = function(e) {
      write(conditionMessage(e), file = stderr_path, append = TRUE)
      stop(e)
    }
  )

  list(
    phase = phase,
    label = label,
    status = "running",
    exit_code = NA_integer_,
    stdout_path = as.character(stdout_path),
    stderr_path = as.character(stderr_path),
    start_time = start_time,
    end_time = NA,
    duration_sec = NA_real_,
    process = proc
  )
}

dispatch_job <- function(expr, rscript_path, timeout_sec, start_time, stdout_path, stderr_path,
                         project_profile) {
  deadline <- proc.time()[["elapsed"]] + timeout_sec -
    as.numeric(difftime(Sys.time(), start_time, units = "secs"))
  timed_out <- function() {
    message <- sprintf("Dispatch timed out after %g seconds.", timeout_sec)
    write(message, file = stderr_path, append = TRUE)
    cli::cli_abort(message, class = "courieR_dispatch_timeout")
  }
  if (proc.time()[["elapsed"]] >= deadline) timed_out()

  evaluate <- function(code) {
    if (is.function(code)) return(code())
    if (is.character(code)) code <- parse(text = code)
    eval(code)
  }

  if (is.null(rscript_path)) {
    child <- callr::r_bg(evaluate, args = list(code = expr),
                         stdout = stdout_path, stderr = stderr_path,
                         user_profile = if (project_profile) "project" else FALSE,
                         supervise = TRUE, cleanup_tree = TRUE)
  } else {
    job_dir <- tempfile("courieR-dispatch-")
    dir.create(job_dir)
    on.exit(unlink(job_dir, recursive = TRUE), add = TRUE)

    input <- file.path(job_dir, "input.rds")
    result <- file.path(job_dir, "result.rds")
    script <- file.path(job_dir, "run.R")
    environment(evaluate) <- baseenv()
    saveRDS(list(evaluate = evaluate, expr = expr), input)
    writeLines(c(
      "args <- commandArgs(trailingOnly = TRUE)",
      "job <- readRDS(args[[1L]])",
      "value <- job$evaluate(job$expr)",
      "saveRDS(value, args[[2L]])"
    ), script)

    # Keep processx's inherited tree marker so cancellation can find this child
    # and its descendants. Strip the monitor's R installation and startup paths.
    env_names <- names(Sys.getenv())
    private_startup <- c("R_HOME", "R_LIBS", "R_LIBS_USER", "R_LIBS_SITE",
                         "R_ENVIRON", "R_ENVIRON_USER", "R_PROFILE", "R_PROFILE_USER")
    Sys.unsetenv(env_names[toupper(env_names) %in% private_startup])
    child <- processx::process$new(
      rscript_path, c("--vanilla", script, input, result),
      stdout = stdout_path, stderr = stderr_path,
      supervise = TRUE, cleanup_tree = TRUE
    )
  }

  on.exit(if (child$is_alive()) child$kill_tree(), add = TRUE, after = FALSE)
  repeat {
    remaining <- deadline - proc.time()[["elapsed"]]
    timeout_ms <- if (is.infinite(remaining)) -1L
    else as.integer(min(ceiling(max(remaining, 0) * 1000), .Machine$integer.max))
    child$wait(timeout_ms)
    if (!child$is_alive()) break
    if (proc.time()[["elapsed"]] >= deadline) {
      child$kill_tree()
      timed_out()
    }
  }

  if (is.null(rscript_path)) return(child$get_result())
  status <- child$get_exit_status()
  if (status != 0L || !file.exists(result)) {
    cli::cli_abort("Rscript dispatch exited with status {status}. See {.path {stderr_path}}.",
                   class = "courieR_subprocess_error")
  }
  readRDS(result)
}
