risk_test_lockfile <- function(path, packages, repo = "https://cloud.r-project.org") {
  jsonlite::write_json(list(
    R = list(Repositories = list(list(Name = "CRAN", URL = repo))),
    Packages = packages
  ), file.path(path, "renv.lock"), auto_unbox = TRUE)
}

risk_test_record <- function(version = "1.0", source = "Repository", repository = "CRAN") {
  list(Version = version, Source = source, Repository = repository)
}

risk_test_reply <- function(...) {
  jsonlite::toJSON(list(...), auto_unbox = TRUE)
}

risk_test_report <- function(purl, ...) {
  list(coordinates = purl, vulnerabilities = list(...))
}

test_that("risk scan uses exact public coordinates while retaining every dependency", {
  withr::local_options(repos = c(CRAN = "https://cloud.r-project.org"))
  project <- withr::local_tempdir()
  writeLines(c("Package: testpkg", "Version: 1.0", "Imports: Public (>= 1.0), Installed",
               "Suggests: Public, Uninstalled, FromPrivate"), file.path(project, "DESCRIPTION"))
  risk_test_lockfile(project, list(
    Public = risk_test_record("1.2-3"),
    Empty = risk_test_record(),
    Missing = risk_test_record(),
    FromPrivate = risk_test_record("2.0", source = "GitHub"),
    BadVersion = risk_test_record("1.0?token=private"),
    BadRecord = "invalid",
    Unscored = risk_test_record()
  ))
  installed <- rbind(
    c("Public", "8.0", "CRAN"), c("Installed", "3.2", "CRAN"),
    c("FromPrivate", "2.0", "CRAN")
  )
  colnames(installed) <- c("Package", "Version", "Repository")
  local_mocked_bindings(inventory_installed = function(...) installed)

  calls <- list()
  local_mocked_bindings(
    risk_scan_unavailable = function() NULL,
    risk_purls = function(packages, versions) paste0("pkg:cran/", packages, "@", versions),
    guide_request = function(purls, timeout) {
      calls[[length(calls) + 1L]] <<- purls
      risk_test_reply(
        risk_test_report("pkg:cran/Empty@1.0"),
        risk_test_report("pkg:cran/Unexpected@2.0", list(id = "unexpected", cvssScore = 10)),
        risk_test_report("pkg:cran/Unscored@1.0", list(id = "unscored", cvssScore = -1)),
        risk_test_report("pkg:cran/Installed@3.2", list(id = "installed", cvssScore = "7.0")),
        risk_test_report("pkg:cran/Public@1.2-3", list(id = "low", cvssScore = 3),
                         list(id = "critical", cvssScore = 9.8),
                         list(id = "invalid", cvssScore = 100))
      )
    }
  )

  local <- take_inventory(project)
  expect_length(calls, 0L)
  scanned <- take_inventory(project, scan_risk = TRUE)
  expect_identical(scanned$package, local$package)
  expect_identical(scanned$source, local$source)
  expect_setequal(calls[[1L]], c("pkg:cran/Public@1.2-3", "pkg:cran/Installed@3.2",
                                "pkg:cran/Empty@1.0", "pkg:cran/Missing@1.0",
                                "pkg:cran/Unscored@1.0"))
  expect_length(calls[[1L]], 5L)
  expect_identical(scanned$lockfile_version[scanned$package == "Public"], rep("1.2-3", 2))
  expect_identical(scanned$scan_version_source[scanned$package == "Installed"], "installed")
  expect_identical(scanned$max_cvss[scanned$package == "Public"], rep(9.8, 2))
  expect_identical(scanned$severity[scanned$package == "Public"], rep("critical", 2))
  expect_identical(scanned$severity[scanned$package == "Installed"], "high")
  expect_true(all(scanned$flagged[scanned$package %in% c("Public", "Installed")]))
  expect_identical(scanned$scan_status[scanned$package == "Empty"], "no_advisories_returned")
  expect_identical(scanned$advisory_count[scanned$package == "Empty"], 0L)
  expect_identical(scanned$scan_status[scanned$package == "Unscored"], "advisories_found")
  expect_true(all(is.na(scanned$flagged[scanned$package %in% c("Empty", "Unscored")])))
  expect_true(all(scanned$scan_status[scanned$package %in%
                                       c("Missing", "Uninstalled", "FromPrivate",
                                         "BadVersion", "BadRecord")] == "unknown"))
})

test_that("unverified repositories and project remotes prevent disclosure", {
  project <- withr::local_tempdir()
  writeLines(c("Package: testpkg", "Version: 1.0", "Imports: Installed",
               "Remotes: private-org/unrelated-repo"), file.path(project, "DESCRIPTION"))
  risk_test_lockfile(project, list(Locked = risk_test_record()),
                     repo = "https://cloud.r-project.org.private.example")
  installed <- matrix(c("Installed", "1.0", "CRAN"), nrow = 1L,
                      dimnames = list(NULL, c("Package", "Version", "Repository")))
  local_mocked_bindings(
    inventory_installed = function(...) installed,
    risk_scan_unavailable = function() stop("An ineligible scan must not load dependencies.")
  )
  result <- take_inventory(project, scan_risk = TRUE)
  expect_setequal(result$package, c("Installed", "Locked"))
  expect_true(all(result$scan_status == "unknown"))
  expect_true(all(is.na(result$purl)))

  writeLines("{ invalid", file.path(project, "renv.lock"))
  expect_warning(result <- take_inventory(project, scan_risk = TRUE), "Could not parse")
  expect_identical(result$scan_status, "unknown")
})

test_that("a private lockfile repository overrides bare installed CRAN metadata", {
  project <- withr::local_tempdir()
  writeLines(c("Package: testpkg", "Version: 1.0", "Imports: PrivateWidget, PublicWidget"),
             file.path(project, "DESCRIPTION"))
  risk_test_lockfile(project, list(Locked = risk_test_record()),
                     repo = "https://packages.private.example")
  installed <- rbind(
    c("PrivateWidget", "1.0", "CRAN", NA),
    c("PublicWidget", "1.0", "CRAN", "https://cloud.r-project.org")
  )
  colnames(installed) <- c("Package", "Version", "Repository", "RemoteRepos")
  calls <- character()
  local_mocked_bindings(
    inventory_installed = function(...) installed,
    risk_scan_unavailable = function() NULL,
    guide_request = function(purls, timeout) {
      calls <<- c(calls, purls)
      risk_test_reply(risk_test_report(purls[[1L]]))
    }
  )
  result <- take_inventory(project, scan_risk = TRUE)
  expect_setequal(result$package, c("PrivateWidget", "PublicWidget", "Locked"))
  expect_identical(calls, "pkg:cran/PublicWidget@1.0")
  expect_identical(result$scan_status,
                   c("unknown", "no_advisories_returned", "unknown"))
  expect_true(is.na(result$purl[result$package == "PrivateWidget"]))

  # DESCRIPTION-only projects can also inherit a private repository alias
  # from the R process that is supplying their installed package metadata.
  unlink(file.path(project, "renv.lock"))
  withr::local_options(repos = c(CRAN = "https://packages.private.example"))
  calls <- character()
  result <- take_inventory(project, scan_risk = TRUE)
  expect_identical(calls, "pkg:cran/PublicWidget@1.0")
  expect_identical(result$scan_status, c("unknown", "no_advisories_returned"))
})

test_that("missing scan setup leaves the offline inventory usable", {
  project <- withr::local_tempdir()
  risk_test_lockfile(project, list(Public = risk_test_record()))
  withr::local_envvar(c(GUIDE_PAT = NA, GUIDE_EMAIL = NA))
  local_mocked_bindings(guide_request = function(...) {
    stop("An unavailable scan must not make an API request.")
  })
  local <- take_inventory(project)
  result <- take_inventory(project, scan_risk = TRUE)
  expect_identical(result$package, local$package)
  expect_identical(result$scan_status, "unavailable")
  expect_match(result$scan_detail, "curl|GUIDE_PAT")
  expect_true(is.na(result$flagged))
  expect_error(take_inventory(project, scan_risk = NA), "scan_risk")
})

test_that("misaligned and malformed reports never become empty advisory results", {
  purls <- c("pkg:cran/Missing@1.0", "pkg:cran/Duplicate@1.0", "pkg:cran/Malformed@1.0",
             "pkg:cran/Zero@1.0", "pkg:cran/Medium@1.0", "pkg:cran/Low@1.0")
  result <- parse_guide_reports(risk_test_reply(
    risk_test_report(purls[2]),
    risk_test_report(purls[2], list(id = "duplicate", cvssScore = 7)),
    list(coordinates = purls[3], vulnerabilities = "invalid"),
    risk_test_report(purls[5], list(id = "medium", cvssScore = 4)),
    risk_test_report(purls[4], list(id = "zero", cvssScore = 0)),
    risk_test_report(purls[6], list(id = "low", cvssScore = 3.9))
  ), purls)
  expect_identical(result$scan_status,
                   c("unknown", "failed", "failed", rep("advisories_found", 3)))
  expect_identical(result$max_cvss, c(rep(NA_real_, 3), 0, 4, 3.9))
  for (malformed in c("{", "{}", "[1, 2]", '{"coordinates":[]}')) {
    expect_true(all(parse_guide_reports(malformed, purls)$scan_status == "failed"))
  }
  expect_true(all(parse_guide_reports("[]", purls)$scan_status == "unknown"))
})

test_that("a batch failure retains other batches and suppresses raw request diagnostics", {
  purls <- sprintf("pkg:cran/fixture%d@1.0", seq_len(101L))
  batch_sizes <- integer()
  local_mocked_bindings(guide_request = function(purls, timeout) {
    batch_sizes <<- c(batch_sizes, length(purls))
    expect_gt(timeout, 0)
    expect_lte(timeout, 10)
    if (length(purls) > 1L) {
      warning("private transport details")
      stop("private token")
    }
    risk_test_reply(risk_test_report(purls))
  })
  expect_silent(result <- guide_risk_reports(purls))
  expect_identical(batch_sizes, c(100L, 1L))
  expect_identical(result$scan_status, c(rep("failed", 100L), "no_advisories_returned"))
  expect_false(any(grepl("private", result$scan_detail)))
})

test_that("Guide uses a fixed endpoint and sends an array even for one coordinate", {
  skip_if_not_installed("curl")
  withr::local_envvar(c(GUIDE_PAT = "fixture-token", GUIDE_EMAIL = "fixture@example.org"))
  options <- NULL
  headers <- NULL
  url <- NULL
  status <- 200L
  local_mocked_bindings(
    new_handle = function(...) {
      options <<- list(...)
      "mock handle"
    },
    handle_setheaders = function(handle, ...) {
      headers <<- list(...)
    },
    curl_fetch_memory = function(target, handle) {
      url <<- target
      list(status_code = status, content = charToRaw("[]"))
    },
    .package = "curl"
  )
  expect_identical(guide_request("pkg:cran/Public@1.0", timeout = 5), "[]")
  expect_identical(url, "https://api.guide.sonatype.com/api/v3/component-report")
  expect_identical(options$username, "fixture@example.org")
  expect_identical(options$password, "fixture-token")
  expect_identical(options$httpauth, 1L)
  expect_false(options$followlocation)
  expect_identical(options$timeout_ms, 5000L)
  expect_identical(as.character(options$postfields), '{"coordinates":["pkg:cran/Public@1.0"]}')
  expect_identical(headers[["Content-Type"]], "application/json")
  status <- 302L
  expect_null(guide_request("pkg:cran/Public@1.0", timeout = 5))
})

test_that("PURLs preserve the documented oysteR CRAN format", {
  expect_identical(risk_purls(c("jsonlite", "Rcpp"), c("1.9.1", "1.0-13")),
                   c("pkg:cran/jsonlite@1.9.1", "pkg:cran/Rcpp@1.0-13"))
})
