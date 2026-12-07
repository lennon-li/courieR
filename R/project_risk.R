scan_inventory_risk <- function(deps, lockfile, installed, installed_rows, may_use_installed) {
  n <- nrow(deps)
  packages <- lockfile[["Packages"]]
  lock_names <- names(packages)
  lock_rows <- match(deps$package, lock_names)
  has_lock <- !is.na(lock_rows)
  deps$scan_version <- deps$installed_version
  deps$scan_version[has_lock] <- deps$lockfile_version[has_lock]
  deps$scan_version_source <- rep(NA_character_, n)
  deps$scan_version_source[has_lock] <- "lockfile"
  deps$scan_version_source[!has_lock & !is.na(deps$scan_version)] <- "installed"
  deps$purl <- rep(NA_character_, n)
  deps$scan_status <- rep("unknown", n)
  deps$scan_detail <- rep("Public CRAN origin could not be verified.", n)
  deps$advisory_count <- rep(NA_integer_, n)
  deps$max_cvss <- rep(NA_real_, n)
  deps$severity <- rep(NA_character_, n)
  deps$flagged <- rep(NA, n)

  # A lockfile entry takes precedence over an installed copy, even when its
  # version is missing or its provenance is private.
  locked_indices <- which(has_lock)
  installed_indices <- which(!has_lock & !is.na(installed_rows) & may_use_installed)
  public_repos <- if (length(locked_indices) + length(installed_indices) > 0L) {
    public_cran_repositories()
  }
  ambiguous <- lock_names[duplicated(lock_names)]
  public_cran <- rep(FALSE, n)
  public_cran[locked_indices] <- vapply(locked_indices, function(i) {
    pkg <- deps$package[[i]]
    !pkg %in% ambiguous &&
      lockfile_public_cran(packages[[lock_rows[[i]]]], pkg, lockfile, public_repos)
  }, logical(1))
  public_cran[installed_indices] <- vapply(installed_rows[installed_indices], function(i) {
    installed_public_cran(as.list(installed[i, ]), lockfile, public_repos)
  }, logical(1))

  valid_version <- grepl("^[0-9]+([.-][0-9]+)+\\z", deps$scan_version, perl = TRUE)
  deps$scan_detail[!valid_version] <- "No exact package version is available."
  valid_package <- grepl("^[A-Za-z]([A-Za-z0-9.]*[A-Za-z0-9])?\\z",
                         deps$package, perl = TRUE)
  deps$scan_detail[!valid_package] <- "Invalid R package name."
  eligible <- which(public_cran & valid_version & valid_package)
  if (!length(eligible)) return(deps)

  unavailable <- risk_scan_unavailable()
  if (!is.null(unavailable)) {
    deps$scan_status[eligible] <- "unavailable"
    deps$scan_detail[eligible] <- unavailable
    return(deps)
  }

  purls <- tryCatch(
    suppressWarnings(risk_purls(deps$package[eligible], deps$scan_version[eligible])),
    error = function(e) character()
  )
  expected <- paste0("pkg:cran/", deps$package[eligible], "@", deps$scan_version[eligible])
  if (!identical(purls, expected)) {
    deps$scan_status[eligible] <- "failed"
    deps$scan_detail[eligible] <- "Could not generate CRAN package coordinates."
    return(deps)
  }
  deps$purl[eligible] <- purls
  reports <- guide_risk_reports(unique(purls))
  matches <- match(purls, reports$purl)
  deps$scan_status[eligible] <- reports$scan_status[matches]
  deps$scan_detail[eligible] <- reports$scan_detail[matches]
  deps$advisory_count[eligible] <- reports$advisory_count[matches]
  deps$max_cvss[eligible] <- reports$max_cvss[matches]

  scored <- which(!is.na(deps$max_cvss))
  scores <- deps$max_cvss[scored]
  deps$severity[scored] <- as.character(cut(
    scores, breaks = c(0, 4, 7, 9, Inf),
    labels = c("low", "medium", "high", "critical"),
    right = FALSE, include.lowest = TRUE
  ))
  deps$severity[scored[scores == 0]] <- "none"
  deps$flagged[scored] <- scores >= 7
  deps
}

public_cran_repositories <- function() {
  mirrors <- tryCatch(
    utils::getCRANmirrors(local.only = TRUE)$URL,
    error = function(e) character()
  )
  sub("/+$", "", c("https://cran.r-project.org", "https://cloud.r-project.org", mirrors))
}

is_public_cran_url <- function(url, public_repos) {
  if (!is.character(url) || length(url) != 1L || is.na(url)) return(FALSE)
  url <- sub("/+$", "", url)
  url %in% public_repos ||
    grepl("^https://(packagemanager\\.posit\\.co|p3m\\.dev)/cran/(latest|[0-9]{4}-[0-9]{2}-[0-9]{2})\\z",
          url, perl = TRUE)
}

has_non_repository_remote <- function(record) {
  remote_type <- inventory_string(record, "RemoteType")
  remote_fields <- c("RemoteUrl", "RemoteHost", "RemoteUsername", "RemoteRepo", "RemoteSubdir")
  has_metadata <- function(field) {
    field %in% names(record) && !identical(record[[field]], NA_character_)
  }
  (has_metadata("RemoteType") && !remote_type %in% c("standard", "cran", "repository")) ||
    any(vapply(remote_fields, has_metadata, logical(1)))
}

lockfile_public_cran <- function(record, package, lockfile, public_repos) {
  if (!is.list(record)) return(FALSE)
  recorded_name <- inventory_string(record, "Package")
  if (("Package" %in% names(record) && !identical(recorded_name, package)) ||
      !inventory_string(record, "Source") %in% c("Repository", "CRAN") ||
      has_non_repository_remote(record)) {
    return(FALSE)
  }
  remote_repos <- inventory_string(record, "RemoteRepos")
  if ("RemoteRepos" %in% names(record) && !is_public_cran_url(remote_repos, public_repos)) {
    return(FALSE)
  }
  repo <- inventory_string(record, "Repository")
  if (is.na(repo)) return(FALSE)
  if (is_public_cran_url(repo, public_repos)) return(TRUE)

  public_cran_alias(repo, lockfile, public_repos)
}

public_cran_alias <- function(repo, lockfile, public_repos, allow_without_config = FALSE) {
  r <- lockfile[["R"]]
  if ("R" %in% names(lockfile) &&
      (sum(names(lockfile) == "R") != 1L || !is.list(r) || is.null(names(r)))) {
    return(FALSE)
  }
  if (!"Repositories" %in% names(r)) return(allow_without_config)

  repos <- r[["Repositories"]]
  if (!is.list(repos) || sum(names(r) == "Repositories") != 1L) return(FALSE)
  repo_names <- vapply(repos, inventory_string, character(1), field = "Name")
  urls <- vapply(repos[repo_names %in% repo], inventory_string, character(1), field = "URL")
  length(urls) > 0L && all(vapply(urls, is_public_cran_url, logical(1), public_repos))
}

installed_public_cran <- function(record, lockfile, public_repos) {
  if (has_non_repository_remote(record)) return(FALSE)
  repo <- inventory_string(record, "Repository")
  remote_repos <- inventory_string(record, "RemoteRepos")
  if (!is.na(remote_repos)) {
    return(is_public_cran_url(remote_repos, public_repos) &&
             (is.na(repo) || repo %in% c("CRAN", "RSPM") || is_public_cran_url(repo, public_repos)))
  }
  if (is_public_cran_url(repo, public_repos)) return(TRUE)
  if (!isTRUE(repo == "CRAN") ||
      !public_cran_alias(repo, lockfile, public_repos, allow_without_config = TRUE)) {
    return(FALSE)
  }

  session_repos <- getOption("repos")
  cran_urls <- session_repos[names(session_repos) %in% repo]
  cran_urls <- cran_urls[!cran_urls %in% "@CRAN@"]
  all(vapply(cran_urls, is_public_cran_url, logical(1), public_repos))
}

risk_scan_unavailable <- function() {
  if (!requireNamespace("curl", quietly = TRUE)) {
    return("The curl package is required for a risk scan.")
  }
  if (!nzchar(trimws(Sys.getenv("GUIDE_PAT")))) {
    return("Set GUIDE_PAT to a Sonatype Guide personal access token.")
  }
  NULL
}

risk_purls <- function(packages, versions) {
  # oysteR 0.1.4 documents the format but has no public PURL generator.
  expected <- paste0("pkg:cran/", packages, "@", versions)
  if (requireNamespace("oysteR", quietly = TRUE) &&
      "generate_purls" %in% getNamespaceExports("oysteR")) {
    generate_purls <- getExportedValue("oysteR", "generate_purls")
    generated <- tryCatch(
      unlist(generate_purls(packages, versions, type = "cran"), use.names = FALSE),
      error = function(e) NULL
    )
    if (identical(generated, expected)) return(generated)
  }
  expected
}

guide_request <- function(purls, timeout) {
  handle <- curl::new_handle(
    username = Sys.getenv("GUIDE_EMAIL"),
    password = Sys.getenv("GUIDE_PAT"),
    httpauth = 1L, # Basic Auth for the Sonatype Guide Compatibility API.
    followlocation = FALSE,
    verbose = FALSE,
    timeout_ms = as.integer(1000 * timeout),
    connecttimeout_ms = as.integer(1000 * min(timeout, 5)),
    maxfilesize_large = 10 * 1024^2,
    postfields = jsonlite::toJSON(list(coordinates = purls), auto_unbox = FALSE)
  )
  curl::handle_setheaders(handle, "Content-Type" = "application/json",
                          Accept = "application/json")
  reply <- curl::curl_fetch_memory(
    "https://api.guide.sonatype.com/api/v3/component-report", handle = handle
  )
  if (reply$status_code != 200L) return(NULL)
  rawToChar(reply$content)
}

guide_risk_reports <- function(purls) {
  reports <- data.frame(
    purl = purls,
    scan_status = rep("unavailable", length(purls)),
    scan_detail = rep("The scan reached its time limit.", length(purls)),
    advisory_count = rep(NA_integer_, length(purls)),
    max_cvss = rep(NA_real_, length(purls)),
    stringsAsFactors = FALSE
  )
  batch_size <- 100L
  deadline <- proc.time()[["elapsed"]] + 30
  for (start in seq.int(1L, length(purls), by = batch_size)) {
    time_left <- deadline - proc.time()[["elapsed"]]
    if (time_left < 0.1) break
    batch <- seq.int(start, min(start + batch_size - 1L, length(purls)))
    body <- tryCatch(
      suppressWarnings(guide_request(purls[batch], timeout = min(time_left, 10))),
      error = function(e) NULL
    )
    reports[batch, -1] <- parse_guide_reports(body, purls[batch])
  }
  reports
}

parse_guide_reports <- function(body, purls) {
  results <- data.frame(
    scan_status = rep("failed", length(purls)),
    scan_detail = rep("The Sonatype Guide request failed.", length(purls)),
    advisory_count = rep(NA_integer_, length(purls)),
    max_cvss = rep(NA_real_, length(purls)),
    stringsAsFactors = FALSE
  )
  if (is.null(body)) return(results)
  results$scan_detail <- "Sonatype Guide returned a malformed report."
  reports <- tryCatch(jsonlite::parse_json(body), error = function(e) NULL)
  if (!is.list(reports) || !is.null(names(reports))) return(results)

  returned <- vapply(reports, inventory_string, character(1), field = "coordinates")
  missing <- !purls %in% returned & !anyNA(returned)
  results$scan_status[missing] <- "unknown"
  results$scan_detail[missing] <- "Sonatype Guide did not return a report for this version."
  for (i in which(purls %in% returned)) {
    matches <- which(returned == purls[[i]])
    if (length(matches) != 1L) next
    report <- reports[[matches]]
    if (sum(names(report) == "vulnerabilities") != 1L) next
    advisories <- report[["vulnerabilities"]]
    if (!is.list(advisories) || !is.null(names(advisories))) next
    if (!length(advisories)) {
      results$scan_status[i] <- "no_advisories_returned"
      results$scan_detail[i] <- "No advisories were returned. The version may be unmatched."
      results$advisory_count[i] <- 0L
      next
    }

    has_id <- !is.na(vapply(advisories, inventory_string, character(1), field = "id"))
    if (!any(has_id)) next
    scores <- vapply(advisories[has_id], guide_cvss, numeric(1))
    results$scan_status[i] <- "advisories_found"
    results$scan_detail[i] <- if (all(has_id)) "" else "Some advisories were malformed."
    results$advisory_count[i] <- sum(has_id)
    if (any(!is.na(scores))) results$max_cvss[i] <- max(scores, na.rm = TRUE)
  }
  results
}

guide_cvss <- function(advisory) {
  if (sum(names(advisory) == "cvssScore") != 1L) return(NA_real_)
  score <- advisory[["cvssScore"]]
  if (is.character(score) && length(score) == 1L) {
    score <- suppressWarnings(as.numeric(score))
  }
  if (is.numeric(score) && length(score) == 1L && is.finite(score) &&
      score >= 0 && score <= 10) {
    return(as.numeric(score))
  }
  NA_real_
}
