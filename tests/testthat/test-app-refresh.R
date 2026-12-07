# Integration test for the post-ship comparison refresh chain:
# refresh_request -> mod_sync observer -> scans (via shared cache) ->
# comparison_out. Uses two real R installations; skipped when unavailable.

mod_path <- testthat::test_path("..", "..", "inst", "app", "modules", "mod_sync.R")
if (!file.exists(mod_path)) {
  mod_path <- system.file("app/modules/mod_sync.R", package = "courieR")
}
helpers_path <- testthat::test_path("..", "..", "inst", "app", "modules", "app_helpers.R")
if (!file.exists(helpers_path)) {
  helpers_path <- system.file("app/modules/app_helpers.R", package = "courieR")
}

test_that("refresh_request refreshes the comparison and reuses cached scans", {
  skip_on_cran()
  skip_if_not_installed("shiny")
  skip_if(mod_path == "" || !file.exists(mod_path), "mod_sync.R not found")

  src <- "/usr/local/bin/Rscript"
  tgt <- "/usr/bin/Rscript"
  skip_if_not(file.exists(src) && file.exists(tgt),
              "needs two local R installations")

  library(shiny)
  `%||%` <- function(a, b) if (is.null(a)) b else a
  source(helpers_path, local = TRUE)
  source(mod_path, local = TRUE)

  # Shared scan cache mirroring server.R, instrumented to count real scans.
  scan_calls <- character(0)
  scan_store <- new.env(parent = emptyenv())
  shared_scans <- list(
    get = function(path, force = FALSE, log = NULL) {
      if (!force && !is.null(scan_store[[path]])) return(scan_store[[path]])
      scan_calls <<- c(scan_calls, path)
      m <- courieR::manifest(rscript_path = path, format = "data.table",
                             timeout_sec = 300L)
      if (!isTRUE(attr(m, "timed_out"))) scan_store[[path]] <- m
      m
    },
    invalidate = function(path) {
      if (!is.null(path) && nzchar(path) &&
          exists(path, envir = scan_store, inherits = FALSE)) {
        rm(list = path, envir = scan_store)
      }
    },
    clear = function() rm(list = ls(envir = scan_store), envir = scan_store)
  )

  comparison_seen <- NULL
  refresh_req <- reactiveVal(NULL)

  testServer(mod_sync_server, args = list(
    install_source_path = reactiveVal(NULL),
    install_target_path = reactiveVal(NULL),
    routes_cache        = reactiveVal(NULL),
    push_error          = function(...) NULL,
    comparison_out      = function(x) { comparison_seen <<- x },
    actionable_out      = function(x) NULL,
    sync_direction_out  = reactiveVal("source_to_target"),
    transfer_mode_out   = reactiveVal("online"),
    refresh_request     = refresh_req,
    shared_scans        = shared_scans
  ), {
    # Simulate the state after a Custom Dispatch ship: both libraries were
    # scanned during the ship, then the shipped-into target was invalidated.
    shared_scans$get(src)
    shared_scans$get(tgt)
    expect_equal(length(scan_calls), 2L)
    shared_scans$invalidate(tgt)

    refresh_req(list(source_path = src, target_path = tgt,
                     changed_paths = tgt, ts = Sys.time()))
    session$flushReact()
  })

  expect_false(is.null(comparison_seen))
  expect_gt(nrow(comparison_seen), 0L)
  expect_true("status" %in% names(comparison_seen))
  # The refresh must rescan ONLY the changed target; the source scan is reused.
  expect_equal(sum(scan_calls == src), 1L)
  expect_equal(sum(scan_calls == tgt), 2L)
})

test_that("startup discovery supplies Tools and is reused through Compare and refresh", {
  app <- testthat::test_path("..", "..", "inst", "app")
  if (!file.exists(file.path(app, "server.R"))) {
    app <- system.file("app", package = "courieR")
  }
  server <- shiny::shinyAppDir(app)$serverFuncSource()

  discovery_calls <- 0L
  probe_failed <- FALSE
  routes <- data.frame(
    version = c("4.6.0", "4.5.0"),
    rscript_path = c("/new/Rscript", "/old/Rscript"),
    library = c("/new/library", "/old/library"),
    is_current = c(TRUE, FALSE)
  )
  local_mocked_bindings(
    find_routes = function() {
      discovery_calls <<- discovery_calls + 1L
      if (probe_failed) stop("Fixture probe failed")
      routes
    },
    manifest = function(rscript_path, ...) {
      data.table::data.table(
        package = "fixture", version = "1.0", source = "CRAN",
        priority = NA_character_, libpath = file.path(dirname(rscript_path), "library")
      )
    },
    .package = "courieR"
  )
  local_mocked_bindings(delay = function(ms, expr) force(expr), .package = "shinyjs")

  shiny::testServer(server, {
    session$flushReact()
    expect_identical(discovery_calls, 1L)
    expect_equal(routes_cache(), routes)
    expect_match(output[["env-pkg_controls"]]$html, "/new/Rscript", fixed = TRUE)

    session$setInputs(
      `sync-install_source` = "/old/Rscript", `sync-install_target` = "/new/Rscript",
      `sync-compare` = 1L
    )
    expect_identical(comparison_rv()$package, "fixture")
    expect_identical(discovery_calls, 1L)

    refresh_request(list(
      source_path = "/old/Rscript", target_path = "/new/Rscript",
      changed_paths = "/new/Rscript"
    ))
    session$flushReact()
    expect_identical(comparison_rv()$package, "fixture")
    expect_match(output[["env-pkg_controls"]]$html, "/old/Rscript", fixed = TRUE)
    expect_identical(discovery_calls, 1L)
  })

  routes <- routes[FALSE, ]
  shiny::testServer(server, {
    session$flushReact()
    expect_identical(discovery_calls, 2L)
    expect_match(output[["env-pkg_controls"]]$html, "No depots detected.", fixed = TRUE)
    error_rv(list(message = "Fixture report"))
    session$flushReact()
    expect_match(utils::URLdecode(session$userData$pending_issue_url),
                 "| Routes | 0 installation(s) detected |", fixed = TRUE)
    expect_identical(discovery_calls, 2L)
  })

  probe_failed <- TRUE
  shiny::testServer(server, {
    session$flushReact()
    expect_identical(discovery_calls, 3L)
    expect_identical(error_rv()$message, "Fixture probe failed")
    expect_match(output[["env-pkg_controls"]]$html, "R installation discovery failed.", fixed = TRUE)
    expect_match(utils::URLdecode(session$userData$pending_issue_url),
                 "| Routes | detection failed |", fixed = TRUE)
  })
})
