# Run in a fresh R session on the affected machine. This prints diagnostics
# without installing packages, changing libraries, or contacting a service.
library(courieR)

cat("Host R:", R.version.string, "\n")
cat("courieR:", as.character(packageVersion("courieR")), "\n")
cat("Loaded package:", find.package("courieR"), "\n")
route_source <- deparse(body(courieR::find_routes))
cat("Case-insensitive library environment filter:",
    any(grepl("toupper", route_source, fixed = TRUE)), "\n\n")

routes <- courieR::find_routes()
print(routes[, c("version", "rscript_path", "home", "library")], row.names = FALSE)
if (!nrow(routes)) stop("courieR did not find any Rscript executables.")

library_vars <- c("R_LIBS", "R_LIBS_USER", "R_LIBS_SITE", "R_HOME")
parent_env <- Sys.getenv()
remove <- toupper(names(parent_env)) %in% library_vars
probe_env <- parent_env[!toupper(names(parent_env)) %in% setdiff(library_vars, "R_HOME")]
probe_env["R_HOME"] <- ""
probe_code <- paste(
  'cat("Version: ", as.character(getRversion()), "\\n", sep = "")',
  'cat("Home: ", R.home(), "\\n", sep = "")',
  'writeLines(paste0("Library: ", .libPaths()))', sep = "; "
)

probe_processx <- function(exe, startup, env = NULL) {
  result <- tryCatch(
    processx::run(exe, c(startup, "-e", probe_code), env = env,
                  timeout = 30, error_on_status = FALSE),
    error = function(e) list(status = "error", stdout = "", stderr = conditionMessage(e))
  )
  cat("Exit:", result$status, "\n")
  cat(result$stdout, sep = "")
  if (nzchar(result$stderr)) cat(result$stderr, sep = "")
}

probe_base <- function(exe) {
  Sys.unsetenv(names(parent_env)[remove])
  on.exit({
    Sys.unsetenv("R_HOME")
    if (any(remove)) do.call(Sys.setenv, as.list(parent_env[remove]))
  })
  Sys.setenv(R_HOME = "")
  result <- tryCatch(
    suppressWarnings(system2(exe, c("--vanilla", "-e", shQuote(probe_code)),
                             stdout = TRUE, stderr = TRUE, timeout = 30)),
    error = function(e) structure(conditionMessage(e), status = "error")
  )
  status <- attr(result, "status")
  cat("Exit:", if (is.null(status)) 0 else status, "\n")
  writeLines(result)
}

for (exe in routes$rscript_path) {
  cat("\n", exe, "\n", sep = "")
  cat("Ordinary startup, inherited environment\n")
  probe_processx(exe, "--no-save")
  cat("Vanilla startup, processx with courieR's probe environment\n")
  probe_processx(exe, "--vanilla", env = probe_env)
  cat("Vanilla startup, base system2 with a scrubbed parent environment\n")
  probe_base(exe)
}
