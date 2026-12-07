#' Scan project dependencies
#'
#' Reads dependencies from `DESCRIPTION` and `renv.lock`. Installed versions
#' come from the current R session's libraries.
#'
#' @param project_path Path to the project.
#' @param scan_risk Set to `TRUE` to send public CRAN package names and exact
#'   versions to Sonatype Guide for a vulnerability lookup. Defaults to
#'   `FALSE`, which keeps inventory local.
#' @return A data.table of discovered dependencies. With `scan_risk = TRUE`,
#'   the result also contains the version considered for the lookup and its
#'   source, the package URL (`purl`) when generated, the lookup outcome and
#'   detail, the advisory count, the highest valid CVSS score, and a severity
#'   flag for scores of 7 or above.
#' @details
#' The optional lookup requires the curl package and a Sonatype Guide personal
#' access token in the `GUIDE_PAT` environment variable. `GUIDE_EMAIL` is
#' optional. Configure credentials in the R process environment.
#' The lookup uses oysteR's public PURL generator when available and supports
#' the same CRAN PURL format without it.
#'
#' The lookup uses the locked version if there is a lockfile entry. Otherwise
#' it uses the installed version. Only versions with evidence of public CRAN
#' origin are sent. Dependencies with unknown or private origins remain in
#' the inventory.
#'
#' Outcomes distinguish unavailable scans, unknown or skipped packages,
#' failed lookups, advisories found, and no advisories returned. An empty
#' advisory list can also indicate that Sonatype did not match the version.
#' Scores of 9 or above are critical, 7 to below 9 are high, 4 to below 7 are
#' medium, positive scores below 4 are low, and 0 has severity `"none"`.
#' Severity and the flag are missing when there is no valid score.
#'
#' @seealso [open_hub()] for the interactive project workflow.
#' @examples
#' \donttest{
#'   take_inventory(tempdir())
#' }
#' @export
take_inventory <- function(project_path, scan_risk = FALSE) {
  if (!is.logical(scan_risk) || length(scan_risk) != 1L || is.na(scan_risk)) {
    cli::cli_abort("`scan_risk` must be TRUE or FALSE.")
  }
  project_path <- fs::path_real(project_path)

  deps <- data.table::data.table(
    package = character(),
    source = character(),
    constraint = character(),
    lockfile_version = character()
  )

  desc_path <- fs::path(project_path, "DESCRIPTION")
  may_use_installed <- TRUE
  if (fs::file_exists(desc_path)) {
    tryCatch({
      d <- desc::desc(desc_path)
      desc_deps <- d$get_deps()
      desc_deps <- desc_deps[desc_deps$type %in% c("Imports", "Depends", "Suggests", "LinkingTo"), ]
      deps <- data.table::data.table(
        package = desc_deps$package,
        source = desc_deps$type,
        constraint = desc_deps$version,
        lockfile_version = rep(NA_character_, nrow(desc_deps))
      )
      if (scan_risk) {
        may_use_installed <- length(d$get_remotes()) == 0L &&
          !d$has_fields("Additional_repositories")
      }
    }, error = function(e) {
      may_use_installed <<- FALSE
      cli::cli_warn("Could not parse {.file {desc_path}}: {e$message}")
    })
  }

  renv_path <- fs::path(project_path, "renv.lock")
  renv_data <- NULL
  if (fs::file_exists(renv_path)) {
    tryCatch({
      renv_data <- jsonlite::read_json(renv_path)
      if (!is.list(renv_data) || is.null(names(renv_data))) {
        stop("Expected a lockfile object.")
      }
      packages <- renv_data[["Packages"]]
      lock_names <- names(packages)
      if (sum(names(renv_data) == "Packages") > 1L ||
          (!is.null(packages) && (!is.list(packages) || is.null(lock_names) ||
                                  any(!nzchar(lock_names))))) {
        stop("Expected named package records.")
      }
      if (length(packages) > 0L) {
        versions <- vapply(packages, inventory_string, character(1), field = "Version")
        deps$lockfile_version <- unname(versions[match(deps$package, lock_names)])
        lock_only <- which(!lock_names %in% deps$package)
        deps <- rbind(deps, data.table::data.table(
          package = lock_names[lock_only],
          source = rep("renv.lock", length(lock_only)),
          constraint = rep("*", length(lock_only)),
          lockfile_version = unname(versions[lock_only])
        ))
      }
    }, error = function(e) {
      renv_data <<- NULL
      may_use_installed <<- FALSE
      cli::cli_warn("Could not parse {.file {renv_path}}: {e$message}")
    })
  }

  deps <- deps[deps$package != "R", ]
  installed <- if (nrow(deps) > 0L) inventory_installed(scan_risk) else NULL
  installed_rows <- match(deps$package, installed[, "Package"])
  deps$installed_version <- if (nrow(deps) > 0L) {
    unname(installed[installed_rows, "Version"])
  } else {
    character()
  }
  deps$target_version <- rep(NA_character_, nrow(deps))
  deps$status <- rep("unknown", nrow(deps))

  if (nrow(deps) == 0L) {
    data.table::setcolorder(deps, c("package", "source", "constraint", "installed_version",
                                  "lockfile_version", "target_version", "status"))
  }
  if (scan_risk) {
    deps <- scan_inventory_risk(deps, renv_data, installed, installed_rows, may_use_installed)
  }
  deps[]
}

inventory_string <- function(record, field) {
  if (!is.list(record) || sum(names(record) == field) != 1L) return(NA_character_)
  value <- record[[field]]
  if (is.character(value) && length(value) == 1L && !is.na(value) && nzchar(value)) {
    return(value)
  }
  NA_character_
}

inventory_installed <- function(scan_risk) {
  fields <- if (scan_risk) {
    c("Repository", "RemoteType", "RemoteRepos", "RemoteUrl", "RemoteHost",
      "RemoteUsername", "RemoteRepo", "RemoteSubdir")
  }
  utils::installed.packages(fields = fields)
}
