test_that("project hub launches keep their own project and scan only after consent", {
  first <- withr::local_tempdir("project-one-")
  second <- withr::local_tempdir("project-two-")
  write_lock <- function(path, package) {
    packages <- stats::setNames(list(list(Version = "1.0", Source = "Repository",
                                         Repository = "https://cloud.r-project.org")), package)
    jsonlite::write_json(list(Packages = packages), file.path(path, "renv.lock"),
                         auto_unbox = TRUE)
  }
  write_lock(first, "First")
  write_lock(second, "Second")

  local_mocked_bindings(runApp = function(appDir, ...) appDir, .package = "shiny")
  calls <- character()
  local_mocked_bindings(
    risk_scan_unavailable = function() NULL,
    risk_purls = function(packages, versions) paste0("pkg:cran/", packages, "@", versions),
    guide_request = function(purls, timeout) {
      calls <<- c(calls, purls)
      jsonlite::toJSON(list(list(coordinates = purls, vulnerabilities = list())),
                       auto_unbox = TRUE)
    }
  )

  first_app <- open_hub(first, launch.browser = FALSE)
  second_app <- hub(second, launch.browser = FALSE)
  ordinary <- hub(launch.browser = FALSE)
  expect_s3_class(first_app, "shiny.appobj")
  expect_s3_class(second_app, "shiny.appobj")
  expect_type(ordinary, "character")
  expect_error(open_hub(file.path(first, "renv.lock")), "must be a project directory")

  shiny::testServer(first_app, {
    panel <- output[["project_risk-panel"]]
    expect_match(panel$html, as.character(fs::path_real(first)), fixed = TRUE)
    expect_match(panel$html, "Send public CRAN package names and exact versions", fixed = TRUE)
    expect_length(calls, 0L)
    session$setInputs(`project_risk-scan` = 1L)
    expect_length(calls, 0L)
    session$setInputs(`project_risk-consent` = TRUE)
    expect_length(calls, 0L)
    session$setInputs(`project_risk-scan` = 2L)
    expect_identical(calls, "pkg:cran/First@1.0")
    expect_match(output[["project_risk-scan_note"]], "7 or higher", fixed = TRUE)
    expect_match(output[["project_risk-dependencies"]], "Lookup outcome", fixed = TRUE)
  })

  shiny::testServer(second_app, {
    expect_match(output[["project_risk-panel"]]$html,
                 as.character(fs::path_real(second)), fixed = TRUE)
    session$setInputs(`project_risk-scan` = 1L)
    expect_identical(calls, "pkg:cran/First@1.0")
    session$setInputs(`project_risk-consent` = TRUE, `project_risk-scan` = 2L)
    expect_identical(calls, c("pkg:cran/First@1.0", "pkg:cran/Second@1.0"))
  })

  shiny::testServer(ordinary, {
    expect_error(output[["project_risk-panel"]], "defined")
    expect_length(calls, 2L)
  })
})
